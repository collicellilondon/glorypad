const assert = require('node:assert/strict');
const { test } = require('node:test');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const src = fs.readFileSync(path.join(__dirname, '..', 'app.js'), 'utf8');
const section = (a,b) => src.slice(src.indexOf(a), src.indexOf(b));

function harness(initial, canFade = true, nativeBridge = null) {
  const audios = [], timers = new Map();
  let tick = 0, now = 0;
  const stored = new Map(initial === undefined ? [] : [['gloryPadMasterVolume', initial]]);
  const document = {hidden:false};
  class Audio {
    constructor(src) {
      Object.assign(this, {src, currentSrc:src, paused:true, loop:false,
        duration:20, currentTime:0, playbackRate:1, handlers:{}});
      this._volume = 1;
      audios.push(this);
    }
    get volume(){return this._volume}
    set volume(v){if(canFade)this._volume = v}
    addEventListener(k,fn){this.handlers[k]=fn}
    removeEventListener(k,fn){if(this.handlers[k]===fn) delete this.handlers[k]}
    emit(k){this.handlers[k]?.()}
    play(){return new Promise((res, rej) => {
      this.resolve = () => {this.paused = false; res()};
      this.reject = rej;
    })}
    pause(){this.paused = true}
  }
  const ctx = vm.createContext({ Audio, document, navigator:{audioSession:{}},
    localStorage:{getItem:k=>stored.get(k)??null,setItem:(k,v)=>stored.set(k,v)},
    performance:{now:()=> now}, window:{
      Capacitor: nativeBridge ? {getPlatform:()=> 'ios',isPluginAvailable:()=> true,Plugins:{GloryPadAudio:nativeBridge}} : undefined,
      setTimeout(fn,ms){const id=++tick;timers.set(id,{fn,ms,interval:false});return id},
      setInterval(fn,ms){const id=++tick;timers.set(id,{fn,ms,interval:true});return id},
      clearTimeout:id=>timers.delete(id), clearInterval:id=>timers.delete(id)
    }, volumeSlider:{}, liveVolumeSlider:{}});
  vm.runInContext(`
    let activePad=null, activeAudio=null, pendingAudio=null, playbackEpoch=0;
    let synthNodes=null, audioContext=null, synthCount=0;
    const managedAudios=new Set();
    const currentLanguage='pt-BR', translations={};
    const currentLibrary={id:'foundation',folder:'fixture'};
    const padA={files:{foundation:'a.wav'}},padB={files:{foundation:'b.wav'}},padC={files:{foundation:'c.wav'}};
    function setActivePad(p){activePad=p}
    function stopSynth(){synthNodes=null}
    function playSynthPad(){synthCount++}
    `+section('const AUDIO_FADE_IN_MS','function lockDarkTheme()')+
    section('function stopCurrentPad()', 'function ensureAudioContext()')+
    section('function updateVolume(', 'function selectLibrary'),ctx);
  const run = s=>vm.runInContext(s,ctx);
  const advance = (ms) => {now +=ms;for (const [id,t] of [...timers]){if(!t.interval)timers.delete(id);t.fn()}};
  return {ctx,audios,document,run,advance};
}
const flush = async()=> {await Promise.resolve();await Promise.resolve();};
test('fresh installation has audible default; explicit zero persists; both sliders follow',()=>{
  const h=harness();
  assert.equal(h.run('masterVolume'),.75);
  assert.equal(h.run('liveVolumeSlider.value'),'75');
  h.run('liveVolumeSlider.value="28";updateVolume({currentTarget:liveVolumeSlider})');
  assert.equal(h.run('masterVolume'),.28);
  assert.equal(h.run('volumeSlider.value'),'28');
  assert.equal(harness('0').run('masterVolume'),0);
});
test('native looping survives delayed timers; foreground handoff follows actual playhead',async()=>{
  const h=harness();
  h.run('playPad(padA)');
  const a=h.audios[0];
  a.resolve();await flush();
  assert.equal(a.loop,true);
  h.advance(5200);
  assert.equal(a.volume,.75);
  h.document.hidden=true;h.run('settleBackgroundAudio()');
  a.currentTime=19.8;a.emit('timeupdate');
  a.currentTime=.2;a.emit('timeupdate');
  assert.equal(h.audios.length,1);
  h.document.hidden=false;h.run('configureAudioLoop(activeAudio,activeAudio.gloryLibrary)');
  a.currentTime=11.7;a.emit('timeupdate');
  assert.equal(h.audios.length,2);
  const b=h.audios[1];assert.equal(b.loop,true);b.resolve();await flush();
  h.advance(9000);
  assert.equal(a.paused,true);assert.equal(b.paused,false);
  assert.equal(h.run('managedAudios.size'),1);
});
test('rapid selection or stop invalidates late play promises without synth fallback',async()=>{
  const h=harness();
  h.run('playPad(padA);playPad(padB)');
  h.audios[0].resolve();await flush();
  assert.equal(h.audios[0].paused,true);
  h.audios[1].resolve();await flush();
  assert.equal(h.run('activePad===padB'),true);
  h.run('stopCurrentPad()');h.advance(1500);
  assert.equal(h.run('managedAudios.size'),0);
  h.run('playPad(padA);stopCurrentPad()');
  h.audios[2].reject();await flush();
  assert.equal(h.run('synthCount'),0);
});
test('failed or cancelled loop successor cannot replace active native loop',async()=>{
  const h=harness();
  h.run('playPad(padA)');const a=h.audios[0];a.resolve();await flush();
  h.advance(5200);a.currentTime=11.7;a.emit('timeupdate');
  h.audios[1].reject();await flush();
  assert.equal(a.loop,true);assert.equal(a.paused,false);
  a.currentTime=12;a.emit('timeupdate');assert.equal(h.audios.length,2);
  a.currentTime=.2;a.emit('timeupdate');a.currentTime=11.7;a.emit('timeupdate');
  assert.equal(h.audios.length,3);
  h.document.hidden=true;h.run('settleBackgroundAudio()');
  h.audios[2].resolve();await flush();
  assert.equal(h.audios[2].paused,true);assert.equal(a.paused,false);
});
test('volume-locked media uses single-source native looping and no duplicate handoff',async()=>{
  const h=harness(undefined,false);
  h.run('playPad(padA)');const a=h.audios[0];a.resolve();await flush();
  a.currentTime=19.5;a.emit('timeupdate');assert.equal(h.audios.length,1);
  h.run('playPad(padB)');const b=h.audios[1];
  assert.equal(a.paused,true);b.resolve();await flush();
  assert.equal(b.loop,true);assert.equal(h.run('managedAudios.size'),1);
  h.run('liveVolumeSlider.value="0";updateVolume({currentTarget:liveVolumeSlider})');
  assert.equal(b.muted,true);
});

test('baked AAC source loops natively without a second player and recovers unexpected stop',async()=>{
  const h=harness();
  h.run('currentLibrary.bakedLoop=true;playPad(padA)');
  const a=h.audios[0];a.resolve();await flush();
  assert.equal(a.loop,true);
  a.currentTime=19.9;a.emit('timeupdate');
  assert.equal(h.audios.length,1);
  a.ended=true;a.paused=true;a.emit('ended');
  assert.equal(a.currentTime,0);assert.equal(a.gloryRecovering,true);
  a.ended=false;a.resolve();await flush();
  assert.equal(a.paused,false);assert.equal(a.loop,true);
  h.run('stopCurrentPad()');
  a.emit('pause');h.advance(2000);
  assert.equal(h.run('activePad'),null);
  assert.equal(h.run('managedAudios.size'),0);
  assert.equal(a.paused,true);
});

test('web fades once on entry over two seconds and stays at selected gain across repeated baked loops',async()=>{
  const h=harness();
  h.run('currentLibrary.bakedLoop=true;playPad(padA)');
  const a=h.audios[0];a.resolve();await flush();
  assert.equal(a.volume,0);
  h.advance(500);assert.ok(a.volume>0 && a.volume<.375);
  h.advance(500);assert.ok(Math.abs(a.volume-.375)<.001);
  h.advance(1000);assert.equal(a.volume,.75);
  for(let i=0;i<8;i++) {a.currentTime=19.99;a.emit('timeupdate');a.currentTime=0;a.emit('timeupdate');h.advance(20000);assert.equal(a.volume,.75);}
  assert.equal(h.audios.length,1);
  h.run('playPad(padB)');const b=h.audios[1];b.resolve();await flush();
  assert.equal(b.volume,0);h.advance(1100);assert.ok(Math.abs(a.volume-.375)<.001);assert.ok(Math.abs(b.volume-.375)<.001);
  h.advance(1100);assert.equal(a.paused,true);assert.equal(b.volume,.75);
  h.run('stopCurrentPad()');h.advance(750);assert.ok(Math.abs(b.volume-.375)<.001);
  h.advance(750);assert.equal(b.paused,true);
});

test('native iOS sends a one-time fade, crossfade, volume and stop to actual plugin; lock leaves loop to native player',async()=>{
  const calls=[];
  const bridge=Object.fromEntries(['playPad','setVolume','stopPad','recover'].map(key=>[key,async args=>{calls.push([key,args]);}]));
  const h=harness(undefined,false,bridge);
  h.run('currentLibrary.bakedLoop=true;playPad(padA)');await flush();
  assert.equal(h.audios.length,0);
  assert.equal(calls[0][0],'playPad');assert.equal(calls[0][1].fadeMs,2000);
  h.document.hidden=true;h.run('settleBackgroundAudio()');h.advance(200000);
  assert.equal(calls.length,1);
  h.document.hidden=false;h.run('recoverNativePad()');await flush();
  assert.equal(calls.at(-1)[0],'recover');
  h.run('playPad(padB)');await flush();
  assert.equal(calls.at(-1)[0],'playPad');assert.equal(calls.at(-1)[1].fadeMs,2200);
  h.run('liveVolumeSlider.value="38";updateVolume({currentTarget:liveVolumeSlider})');
  assert.equal(calls.at(-1)[0],'setVolume');assert.equal(calls.at(-1)[1].volume,.38);
  h.run('stopCurrentPad()');assert.equal(calls.at(-1)[0],'stopPad');assert.equal(calls.at(-1)[1].fadeMs,1500);
  const count=calls.length;h.advance(3000);assert.equal(calls.length,count);
});

test('native rejection falls back to verified web player only after native stop',async()=>{
  const calls=[];
  const bridge={playPad:async()=>{calls.push('play');throw Error('fixture')},stopPad:async()=>{calls.push('stop')}};
  const h=harness(undefined,true,bridge);
  h.run('currentLibrary.bakedLoop=true;playPad(padA)');
  for(let i=0;i<10;i++)await flush();
  assert.deepEqual(calls,['play','stop']);
  assert.equal(h.audios.length,1);h.audios[0].resolve();await flush();
  assert.equal(h.audios[0].loop,true);
});

test('rapid web A/B/C switch preserves older fading tail and releases all sources',async()=>{
  const h=harness();
  h.run('currentLibrary.bakedLoop=true;playPad(padA)');const a=h.audios[0];a.resolve();await flush();
  h.advance(2000);
  h.run('playPad(padB)');const b=h.audios[1];b.resolve();await flush();
  h.advance(350);
  h.run('playPad(padC)');const c=h.audios[2];c.resolve();await flush();
  assert.equal(a.paused,false);
  assert.equal(b.paused,false);
  assert.equal(c.paused,false);
  h.advance(2200);
  assert.equal(a.paused,true);
  assert.equal(b.paused,true);
  assert.equal(c.paused,false);
  assert.equal(h.run('managedAudios.size'),1);
  assert.equal(c.volume,.75);
});
