# GloryPad 1.1 – offline-first native playback validation

This branch is isolated for engineering QA. Its Codemagic configuration contains
only a free Mac mini M2 simulator diagnostics workflow: no signing, IPA,
App Store Connect integration or TestFlight upload. Keep the working build 4.

## Audio backend
The production Capacitor plugin uses an AVAudioEngine graph on a serial worker.
Each voice decodes an existing packaged AAC buffer, schedules it with .loops,
and routes through a dedicated AVAudioMixerNode. No new audio is generated.
A common smooth gain-envelope function drives each voice and master gain.
Native control updates every 10 ms; the engine repeats PCM without a timer.
Entry 2s, crossfade 2.2s, stop 1.5s; rapid normal three-note changes retain
older tails until their own fade ends. Combined voice gain is capped to reduce
clipping. Playback-session category and background-audio entitlement stay active
when playing. The JS watchdog and fixed-volume web fallback remain intact.

## Hardware-free simulator gate
1. Compile the ordinary app for simulator, launch normally for 15 seconds,
   capture screenshot and terminate. No pad is played.
2. Relaunch with --glorypad-audio-offline-qa. In simulator builds only, the
   root controller is an offline validation screen, not WKWebView or the
   native realtime plugin. It creates no AVAudioSession or output-device route.
3. The same PadMixer, AVAudioPlayerNodes, per-voice mixers, existing AAC
   buffers and envelope control function run in AVAudioEngine manual offline
   rendering mode. This mode is established before starting the engine and is
   asserted again before every render. Apple documents that manual rendering
   has no connected audio device.
4. Render actual stereo PCM versus a same-source reference for entry/stop,
   through an actual full C loop boundary, crossfade to E, rapid E/C/G tails,
   master volume and stop silence. Missing reports and any failed check fail
   CI. Report schema 2, mode offline-manual-rendering. Capture progress
   and stack sample if necessary.

The user's existing assets are not modified; build process still prepares all
48 AAC loops from their supplied originals. QA uses the existing C/E/G loops.
Do not treat offline output as proof that real iOS audio plays or stays active
when locked.

## Mandatory real-device gate (before release)
On a test iPhone with the private build and functional output route:
- start each of the four collections; audition all 12 notes, especially C/E/G;
- hear 2s fade from silence, 2.2s crossfade, 1.5s stop and rapid C/E/G changes;
- leave at least one pad playing through a complete loop plus 30 seconds,
  including screen lock; repeat audio switch, lock/unlock and background/return;
- verify master volume, pause/stop, tuner transition, phone/route interruption
  and recovery, no duplicate/stale voices or UI hang, airplane mode;
- assess speaker and Bluetooth/output routes, and memory after rapid switching.
- Keep build 4 available until these physical checks pass. This branch must not
  upload or publish without explicit release direction. A future separate
  internal-only test delivery needs approval after offline QA report.
