const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const vm=require('node:vm');
const root=path.resolve(__dirname,'..');
const source=fs.readFileSync(path.join(root,'app.js'),'utf8');
const prefix=source.slice(0,source.indexOf('const soundCategories'));
const metadata=vm.runInNewContext(prefix+';({pads,padLibraries})');
assert.equal(metadata.pads.length,12);
assert.equal(metadata.padLibraries.length,4);
let total=0,count=0;
for(const lib of metadata.padLibraries)for(const pad of metadata.pads){
 const asset=path.join(root,'www',lib.folder,pad.files[lib.id]);
 assert.ok(fs.existsSync(asset),asset);
 const stat=fs.statSync(asset);
 assert.ok(stat.size>1000,asset+' empty');
 total+=stat.size; count++;
}
assert.equal(count,48);
assert.ok(fs.existsSync(path.join(root,'www','support.html')));
console.log('48 offline pad files in four collections, bytes:',total);
const report=JSON.parse(fs.readFileSync(path.join(root,'www','pad-loop-report.json'),'utf8'));
assert.equal(report.length,48);
for(const row of report){
 assert.ok(row.loopSeconds>12 && row.overlap>=1);
 assert.ok(row.edgeDb.every(db=>db>=row.medianDb-16),row.file+' quiet loop boundaries');
 assert.ok(row.bytes>1000);
}
console.log('48 baked continuous cycles verified; all retained sustained audio.');
