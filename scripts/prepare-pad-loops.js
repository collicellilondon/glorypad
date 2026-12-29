/**
 * Build seamless loops from the user's existing audio assets. Originals remain
 * unchanged in the repository. Each output contains one continuous circular
 * audio cycle, using a baked overlap rather than overlapping media elements.
 */
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync, spawn } = require("node:child_process");
const root = path.resolve(__dirname, "..");
const dirs = ["pads-foundations", "pads-organic", "pads-studio", "pads-warm"];
const RATE = 8000;
function ffmpegPath() {
  if (process.env.FFMPEG_PATH) return process.env.FFMPEG_PATH;
  if (spawnSync("ffmpeg", ["-version"], {stdio:"ignore"}).status === 0) return "ffmpeg";
  try { const binary = require("ffmpeg-static"); if (binary && fs.existsSync(binary)) return binary; } catch (_) {}
  throw new Error("FFmpeg required to prepare continuous pad assets");
}
const ffmpeg = ffmpegPath();
function run(args) {
  return new Promise((resolve,reject)=>{
    const p=spawn(ffmpeg,args,{stdio:["ignore","pipe","pipe"]});
    const chunks=[],errors=[];
    p.stdout.on("data",b=>chunks.push(b));p.stderr.on("data",b=>errors.push(b));
    p.on("error",reject);p.on("close",code=>code===0?resolve({data:Buffer.concat(chunks),warnings:Buffer.concat(errors).toString("utf8")}):reject(new Error(Buffer.concat(errors).toString("utf8"))));
  });
}
function levels(buffer) {
  const count=Math.floor(buffer.length/4), duration=count/RATE, bins=[];
  for(let pos=0;pos+RATE<=count;pos+=RATE){
    let sum=0;for(let i=pos;i<pos+RATE;i++){const v=buffer.readFloatLE(i*4);sum+=v*v;}
    bins.push(10*Math.log10(sum/RATE+1e-18));
  }
  if(bins.length<12)throw Error("Pad source too short");
  const sorted=[...bins].sort((a,b)=>a-b);
  return {duration,bins,median:sorted[Math.floor(sorted.length/2)]};
}
function selectLoop({duration,bins,median}) {
  const threshold=median-10;
  let start=0;
  while(start+2<Math.min(18,bins.length) && !bins.slice(start,start+3).every(v=>v>=threshold)) start++;
  let end=bins.length;
  while(end-3>Math.max(start+8,bins.length-20) && !bins.slice(end-3,end).every(v=>v>=threshold)) end--;
  // Keep fractional final portion if the last windows are already stable.
  if(end===bins.length)end=duration;
  const overlap=Math.min(4,(end-start)/4);
  if(end-start<12 || overlap<1)throw Error("Unable to locate sustained loop");
  return{start,end,overlap};
}
const seconds=n=>n.toFixed(4);
async function prepare(file, output) {
  const decoded=await run(["-v","error","-i",file,"-ac","1","-ar",String(RATE),"-f","f32le","-"]);
  const stats=levels(decoded.data), {start,end,overlap}=selectLoop(stats);
  const t=seconds, filter=[
    "[0:a]asplit=3[h0][m0][t0]",
    `[h0]atrim=start=${t(start)}:end=${t(start+overlap)},asetpts=PTS-STARTPTS[h]`,
    `[m0]atrim=start=${t(start+overlap)}:end=${t(end-overlap)},asetpts=PTS-STARTPTS[m]`,
    `[t0]atrim=start=${t(end-overlap)}:end=${t(end)},asetpts=PTS-STARTPTS[t]`,
    `[t][h]acrossfade=d=${t(overlap)}:c1=tri:c2=tri[b]`,
    "[m][b]concat=n=2:v=0:a=1[out]"
  ].join(";");
  fs.mkdirSync(path.dirname(output),{recursive:true});
  await run(["-v","error","-y","-i",file,"-filter_complex",filter,"-map","[out]","-c:a","aac","-b:a","192k","-movflags","+faststart",output]);
  const verify=await run(["-v","error","-i",output,"-ac","1","-ar",String(RATE),"-f","f32le","-"]);
  if(verify.warnings.trim())throw Error("Decode error in prepared pad "+output+": "+verify.warnings);
  const checked=levels(verify.data);
  const quiet=checked.bins.filter(db=>db<checked.median-24).length;
  const startDb=checked.bins[0],endDb=checked.bins.at(-1);
  if(quiet>0 || startDb<checked.median-16 || endDb<checked.median-16)
    throw Error("Silent section in prepared loop "+output+" "+JSON.stringify({quiet,startDb,endDb,median:checked.median}));
  return {file:path.relative(root,file),sourceSeconds:+stats.duration.toFixed(2),loopSeconds:+checked.duration.toFixed(2),start,end:+end.toFixed(3),overlap,edgeDb:[+startDb.toFixed(2),+endDb.toFixed(2)],medianDb:+checked.median.toFixed(2),sourceDecodeWarning:Boolean(decoded.warnings.trim()),bytes:fs.statSync(output).size};
}
async function main(){
  const source=process.argv[2] ? path.resolve(process.argv[2]) : root;
  const dest=process.argv[3] ? path.resolve(process.argv[3]) : path.join(root,"www");
  const files=dirs.flatMap(dir=>fs.readdirSync(path.join(source,"assets",dir)).filter(f=>f.toLowerCase().endsWith(".mp3")).sort().map(f=>({file:path.join(source,"assets",dir,f),output:path.join(dest,"assets",dir,f.replace(/\.mp3$/i,".m4a"))})));
  if(files.length!==48)throw Error("Expected all 48 original pads, found "+files.length);
  const report=[];
  let cursor=0;
  async function worker(){while(cursor<files.length){const n=cursor++; const x=files[n];report[n]=await prepare(x.file,x.output);console.log("Loop verified:",path.basename(path.dirname(x.output)),path.basename(x.output),report[n].loopSeconds+"s");}}
  await Promise.all(Array.from({length:4},worker));
  fs.writeFileSync(path.join(dest,"pad-loop-report.json"),JSON.stringify(report,null,2));
  console.log("Validated all 48 continuously looping AAC pad files; originals unchanged.");
}
main().catch(e=>{console.error(e);process.exitCode=1});
