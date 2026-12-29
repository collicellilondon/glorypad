# GloryPad 1.1 – offline-first native playback validation

This branch is isolated for engineering QA. Its Codemagic configuration contains
only a free Mac mini M2 simulator diagnostics workflow: no signing, IPA,
App Store Connect integration or TestFlight upload. Keep the working build 4.

## Audio backend
The production Capacitor plugin uses an AVAudioEngine graph on a serial worker.
Each voice opens an existing packaged AAC and decodes a bounded 12-slot
PCM streaming ring. Each slot is 32768 frames; at 44.1 kHz stereo Float32
that is 3 MiB per voice and about nine seconds of native queued audio.
There are at most eight voices (24 MiB exact PCM pool cap, excluding engine
and decoder overhead). The native worker refills using the actual
AVAudioPlayerNode player timeline, never reusing a buffer until the render
position has passed its end. At EOF a fresh AAC decoder starts the existing
loop at PCM frame zero, no gap padding or gain reset. No new audio is
generated. The common smooth gain-envelope function drives each voice and
master gain, updated every 10 ms. Entry 2s, crossfade 2.2s, stop 1.5s;
normal rapid three-note changes retain tails until their original deadline.
Under extreme tapping, the quietest retiring voice fades over 120ms before
the next note is admitted; never an abrupt slot eviction. Combined voice
gain is capped to avoid excess overlap. Playback-session category and
background-audio entitlement stay active when playing. The JS watchdog and fixed-volume web fallback remain intact.

## Hardware-free simulator gate
1. Compile the ordinary app for simulator, launch normally for 15 seconds,
   capture screenshot and terminate. No pad is played.
2. Relaunch with --glorypad-audio-offline-qa. In simulator builds only, the
   root controller is an offline validation screen, not WKWebView or the
   native realtime plugin. It creates no AVAudioSession or output-device route.
3. The same PadMixer, AVAudioPlayerNodes, per-voice mixers, existing AAC
   buffers streaming ring/refill method and envelope control function run in AVAudioEngine manual offline
   rendering mode. This mode is established before starting the engine and is
   asserted again before every render. Apple documents that manual rendering
   has no connected audio device.
4. Render actual stereo PCM versus a same-source reference for entry/stop,
   through full Foundation C, Studio C and Warm C cycle boundaries, comparing
   rendered head/wrap samples, monitoring minimum quarter-second RMS throughout
   each cycle, crossfade to E, rapid E/C/G and Warm/Warm/Studio tails, master
   volume and stop silence. Stress 12 rapid selections, measure exact PCM pool
   bytes and process resident memory; verify no abrupt recycling. Missing reports and any failed check fail
   CI. Report schema 3, mode offline-manual-rendering-streamed. Capture progress
   and stack sample if necessary.

The user's existing assets are not modified; build process still prepares all
48 AAC loops from their supplied originals. QA uses existing Foundation C/E/G, Studio C/G and Warm C/E loops.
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

### Additional loop fidelity gate
The first streaming run exposed invalid node timestamps, fixed before querying player time. Next run retained nonzero PCM over 64/174/291s and identical settled RMS for same-rate assets, but the initial 0–200ms comparison against a newly-started mixer failed. This strict audit now reports that original error in addition to comparing the identical 50–230ms steady-state window. It verifies the exact first PCM block (all Float32 bits) across the decoder reopen, exact native source-frame count before wrap, no early EOF, no silence, and seam sample jump against neighboring waveform deltas. This separates startup mixer priming from actual content continuity; it does not assert physical audibility. Tolerances on steady PCM remain unchanged.