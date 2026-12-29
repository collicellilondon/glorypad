const pads = [
  { label: "C", relative: "Am", source: "D\u00f3", files: { ambient: "D\u00f3.wav", foundation: "C.m4a", organic: "C.m4a", studio: "C.m4a", warm: "C.m4a" }, frequency: 261.63 },
  { label: "C#", relative: "A#m", source: "D\u00f3#", files: { ambient: "D\u00f3#.wav", foundation: "C#.m4a", organic: "Db.m4a", studio: "Cs.m4a", warm: "Cs.m4a" }, frequency: 277.18 },
  { label: "D", relative: "Bm", source: "R\u00e9", files: { ambient: "R\u00e9.wav", foundation: "D.m4a", organic: "D.m4a", studio: "D.m4a", warm: "D.m4a" }, frequency: 293.66 },
  { label: "D#", relative: "Cm", source: "R\u00e9#", files: { ambient: "R\u00e9#.wav", foundation: "Eb.m4a", organic: "Eb.m4a", studio: "Ds.m4a", warm: "Ds.m4a" }, frequency: 311.13 },
  { label: "E", relative: "C#m", source: "Mi", files: { ambient: "Mi.wav", foundation: "E.m4a", organic: "E.m4a", studio: "E.m4a", warm: "E.m4a" }, frequency: 329.63 },
  { label: "F", relative: "Dm", source: "F\u00e1", files: { ambient: "F\u00e1.wav", foundation: "F.m4a", organic: "F.m4a", studio: "F.m4a", warm: "F.m4a" }, frequency: 349.23 },
  { label: "F#", relative: "D#m", source: "F\u00e1#", files: { ambient: "F\u00e1#.wav", foundation: "Gb.m4a", organic: "Gb.m4a", studio: "Fs.m4a", warm: "Fs.m4a" }, frequency: 369.99 },
  { label: "G", relative: "Em", source: "Sol", files: { ambient: "Sol.wav", foundation: "G.m4a", organic: "G.m4a", studio: "G.m4a", warm: "G.m4a" }, frequency: 392.0 },
  { label: "G#", relative: "Fm", source: "Sol#", files: { ambient: "Sol#.wav", foundation: "Ab.m4a", organic: "Ab.m4a", studio: "Gs.m4a", warm: "Gs.m4a" }, frequency: 415.3 },
  { label: "A", relative: "F#m", source: "L\u00e1", files: { ambient: "L\u00e1.wav", foundation: "A.m4a", organic: "A.m4a", studio: "A.m4a", warm: "A.m4a" }, frequency: 440.0 },
  { label: "A#", relative: "Gm", source: "L\u00e1#", files: { ambient: "L\u00e1#.wav", foundation: "Bb.m4a", organic: "Bb.m4a", studio: "As.m4a", warm: "As.m4a" }, frequency: 466.16 },
  { label: "B", relative: "G#m", source: "Si", files: { ambient: "Si.wav", foundation: "B.m4a", organic: "B.m4a", studio: "B.m4a", warm: "B.m4a" }, frequency: 493.88 },
];

const padLibraries = [
  { id: "foundation", name: "Foundation", folder: "assets/pads-foundations", bakedLoop: true },
  { id: "organic", name: "Organic", folder: "assets/pads-organic", bakedLoop: true },
  { id: "studio", name: "Studio", folder: "assets/pads-studio", bakedLoop: true, loopCrossfadeMs: 8000 },
  { id: "warm", name: "Warm", folder: "assets/pads-warm", bakedLoop: true, loopCrossfadeMs: 8000 },
];

const soundCategories = [
  { id: "all", labels: { "pt-BR": "Todos", en: "All" }, icon: "all" },
  { id: "pads", labels: { "pt-BR": "Pads", en: "Pads" }, icon: "pads" },
  { id: "worship", labels: { "pt-BR": "Worship", en: "Worship" }, icon: "worship" },
  { id: "ambient", labels: { "pt-BR": "Ambient", en: "Ambient" }, icon: "ambient" },
  { id: "keys", labels: { "pt-BR": "Keys", en: "Keys" }, icon: "keys" },
  { id: "textures", labels: { "pt-BR": "Textures", en: "Textures" }, icon: "textures" },
  { id: "atmospheres", labels: { "pt-BR": "Atmospheres", en: "Atmospheres" }, icon: "atmospheres" },
  { id: "favorites", labels: { "pt-BR": "Favoritos", en: "Favorites" }, icon: "favorites" },
];

const soundCollectionMeta = {
  foundation: { number: "01", categories: ["pads", "worship", "ambient"], tags: ["base", "foundation", "pad", "worship"], isFavorite: false },
  organic: { number: "02", categories: ["pads", "ambient", "textures"], tags: ["organic", "pad", "texture", "ambient"], isFavorite: false },
  studio: { number: "03", categories: ["pads", "worship", "atmospheres"], tags: ["studio", "pad", "worship", "atmosphere"], isFavorite: false },
  warm: { number: "04", categories: ["pads", "worship", "ambient"], tags: ["warm", "pad", "worship", "ambient"], isFavorite: false },
};

const padsGrid = document.querySelector("#padsGrid");
const activeNote = document.querySelector("#activeNote");
const pulseRing = document.querySelector("#pulseRing");
const volumeSlider = document.querySelector("#volume");
const liveVolumeSlider = document.querySelector("#liveVolume");
const homeButton = document.querySelector("#homeButton");
const topHomeButton = document.querySelector("#topHomeButton");
const homeConfigButton = document.querySelector("#homeConfigButton");
const homeScreen = document.querySelector("#homeScreen");
const padsScreen = document.querySelector("#padsScreen");
const phoneShell = document.querySelector(".phone-shell");
const SPLASH_DURATION_MS = 3000;
const settingsButton = document.querySelector("#settingsButton");
const backToLiveButton = document.querySelector("#backToLiveButton");
const liveView = document.querySelector("#liveView");
const soundsView = document.querySelector("#soundsView");
const tunerView = document.querySelector("#tunerView");
const toneSelect = document.querySelector("#toneSelect");
const languageSelect = document.querySelector("#languageSelect");
const libraryList = document.querySelector("#soundCollectionList") || document.querySelector("#libraryList");
const soundCategoryList = document.querySelector("#soundCategoryList");
const soundsSearchButton = document.querySelector("#soundsSearchButton");
const soundsSearchPanel = document.querySelector("#soundsSearchPanel");
const soundsSearchInput = document.querySelector("#soundsSearchInput");
const miniLibraryName = document.querySelector("#miniLibraryName");
const modeTabs = document.querySelectorAll("[data-view]");
const instrumentSelect = document.querySelector("#instrumentSelect");
const instrumentCards = document.querySelector("#instrumentCards");
const tunerStatusDot = document.querySelector("#tunerStatusDot");
const tunerStage = document.querySelector("#tunerStage");
const tunerPrompt = document.querySelector("#tunerPrompt");
const tunerNote = document.querySelector("#tunerNote");
const tunerNoteDetail = document.querySelector("#tunerNoteDetail");
const tunerFrequency = document.querySelector("#tunerFrequency");
const tunerNeedle = document.querySelector("#tunerNeedle");
const tunerCents = document.querySelector("#tunerCents");
const tunerStrings = document.querySelector("#tunerStrings");
const chromaticNotesElement = document.querySelector("#chromaticNotes");

let activePad = null;
let activeAudio = null;
let pendingAudio = null;
let playbackEpoch = 0;
let audioContext = null;
let synthNodes = null;
let currentLibrary = padLibraries[0];
let splashTimer = null;
const managedAudios = new Set();
let currentLanguage = localStorage.getItem("gloryPadLanguage") || "pt-BR";
let currentView = "live";
let currentSoundCategory = "all";
let favoriteLibraries = new Set();
try {
  const saved = JSON.parse(localStorage.getItem("gloryPadFavoriteLibraries") || "[]");
  if (Array.isArray(saved)) favoriteLibraries = new Set(saved.filter(id => padLibraries.some(lib => lib.id === id)));
} catch (_) {}
let soundSearchQuery = "";
let tunerController = null;
let tunerState = null;
let tunerFrame = null;
let currentInstrument = window.GloryPadTunerCore?.instruments?.[0] || null;
let isInstrumentCarouselOpen = false;
const TUNER_MIN_CENTS = -50;
const TUNER_MAX_CENTS = 50;
const TUNER_IN_TUNE_CENTS = 5;
const TUNER_MAX_NEEDLE_ANGLE = 20;
const CHROMATIC_NOTES = ["A", "A#", "B", "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#"];

const translations = {
  "pt-BR": {
    activePad: "Pad ativo",
    appEntry: "Entrada do app",
    appModes: "Modos do app",
    backToEntry: "Voltar para entrada",
    backToLive: "Voltar ao vivo",
    collections: "Coleções",
    chromaticNotes: "Notas cromáticas",
    keyRelative: "Tom / relativa",
    language: "Idioma",
    live: "Ao Vivo",
    livePads: "Pads ao vivo",
    noCollections: "Nenhuma colecao disponivel.",
    none: "Nenhum",
    centsMeter: "Medidor de cents",
    comingSoon: "Em breve",
    flatHint: "Grave",
    flatLabel: "b Baixo",
    inTuneHint: "Afinado",
    instrument: "Instrumento",
    instrumentStrings: "Cordas do instrumento",
    playString: "Toque a corda",
    selectInstrument: "Selecione o instrumento",
    searchSounds: "Buscar sons",
    sharpHint: "Agudo",
    sharpLabel: "# Agudo",
    soundList: "Lista de sons",
    soundCategories: "Categorias de sons",
    sounds: "Sons",
    twelveKeys: "Pads das 12 tonalidades",
    tuner: "Afinador",
    tunerMicError: "Permita o microfone para usar o afinador",
    tunerPrivacy: "O audio do microfone e processado localmente e nunca e gravado ou enviado.",
    tunerTool: "Ferramenta",
    volume: "Volume",
  },
  en: {
    activePad: "Active pad",
    appEntry: "App intro",
    appModes: "App modes",
    backToEntry: "Back to intro",
    backToLive: "Back to live",
    collections: "Collections",
    chromaticNotes: "Chromatic notes",
    keyRelative: "Key / relative",
    language: "Language",
    live: "Live",
    livePads: "Live pads",
    noCollections: "No collections available.",
    none: "None",
    centsMeter: "Cents meter",
    comingSoon: "Coming soon",
    flatHint: "Flat",
    flatLabel: "b Low",
    inTuneHint: "In tune",
    instrument: "Instrument",
    instrumentStrings: "Instrument strings",
    playString: "Play a string",
    selectInstrument: "Select instrument",
    searchSounds: "Search sounds",
    sharpHint: "Sharp",
    sharpLabel: "# High",
    soundList: "Sound list",
    soundCategories: "Sound categories",
    sounds: "Sounds",
    twelveKeys: "Pads for the 12 keys",
    tuner: "Tuner",
    tunerMicError: "Allow microphone access to use the tuner",
    tunerPrivacy: "Microphone audio is processed locally and is never recorded or sent.",
    tunerTool: "Tool",
    volume: "Volume",
  },
};

const libraryNames = {
  foundation: { "pt-BR": "Base", en: "Foundation" },
  organic: { "pt-BR": "Orgânico", en: "Organic" },
  studio: { "pt-BR": "Estúdio", en: "Studio" },
  warm: { "pt-BR": "Warm", en: "Warm" },
};

const AUDIO_FADE_IN_MS = 2000;
const AUDIO_FADE_OUT_MS = 2200;
const STOP_FADE_MS = 1500;
const AUDIO_FADE_FRAME_MS = 30;
const DEFAULT_LOOP_CROSSFADE_MS = 9000;
const LOOP_START_GUARD_MS = 420;
const DEFAULT_MASTER_VOLUME = 0.75;
const clamp = (value, min, max) => Math.min(Math.max(value, min), max);
const readStoredVolume = () => {
  const rawVolume = localStorage.getItem("gloryPadMasterVolume");
  if (rawVolume === null || rawVolume.trim() === "") return DEFAULT_MASTER_VOLUME;
  const storedVolume = Number(rawVolume);
  return Number.isFinite(storedVolume) ? clamp(storedVolume, 0, 1) : DEFAULT_MASTER_VOLUME;
};
let masterVolume = readStoredVolume();
let nativePadActive = false;
let nativePadUnavailable = false;
let nativeRecoveryTimer = null;

function getNativePadBridge() {
  if (nativePadUnavailable) return null;
  const cap = window.Capacitor;
  if (cap?.getPlatform?.() !== "ios" || !cap.isPluginAvailable?.("GloryPadAudio")) return null;
  return cap.Plugins?.GloryPadAudio || cap.registerPlugin?.("GloryPadAudio") || null;
}

function clearNativeRecovery() {
  window.clearInterval(nativeRecoveryTimer);
  nativeRecoveryTimer = null;
}

function recoverNativePad() {
  if (!nativePadActive || !activePad || document.hidden) return;
  getNativePadBridge()?.recover?.({ epoch: playbackEpoch }).catch(() => {});
}

function stopNativePad(immediate = false) {
  clearNativeRecovery();
  if (!nativePadActive && !immediate) return;
  nativePadActive = false;
  getNativePadBridge()?.stopPad({ epoch: playbackEpoch, fadeMs: immediate ? 0 : STOP_FADE_MS }).catch(() => {});
}
const masterGainValue = () => masterVolume;
const smoothFade = (progress) => progress * progress * progress * (progress * (progress * 6 - 15) + 10);
const t = (key) => translations[currentLanguage]?.[key] || translations["pt-BR"][key] || key;

function syncVolumeSliders() {
  [volumeSlider, liveVolumeSlider].forEach((slider) => {
    if (slider) slider.value = String(Math.round(masterVolume * 100));
  });
}
syncVolumeSliders();

function setAudioSessionType(type) {
  try {
    if (navigator.audioSession) navigator.audioSession.type = type;
  } catch (_) {
    // Unsupported WebViews still use the native app's audio session.
  }
}

function clearAudioFade(audio) {
  if (!audio?.gloryFadeTimer) return;
  window.clearInterval(audio.gloryFadeTimer);
  audio.gloryFadeTimer = null;
}

function clearAudioLoop(audio) {
  if (!audio) return;
  window.clearTimeout(audio.gloryLoopTimer);
  audio.gloryLoopTimer = null;
  if (audio.gloryRecoveryTimer) window.clearInterval(audio.gloryRecoveryTimer);
  audio.gloryRecoveryTimer = null;
  if (audio.gloryRecoveryHandler) {
    ["ended", "pause", "error", "canplay"].forEach(event => audio.removeEventListener(event, audio.gloryRecoveryHandler));
    audio.gloryRecoveryHandler = null;
  }
  if (audio.gloryLoopHandler) {
    ["loadedmetadata", "timeupdate", "playing", "ratechange"].forEach((event) => {
      audio.removeEventListener(event, audio.gloryLoopHandler);
    });
    audio.gloryLoopHandler = null;
  }
}

function disposeAudio(audio, shouldReset = true) {
  if (!audio) return;
  clearAudioLoop(audio);
  clearAudioFade(audio);
  audio.pause();
  if (shouldReset) {
    try { audio.currentTime = 0; } catch (_) {}
  }
  managedAudios.delete(audio);
  if (pendingAudio === audio) pendingAudio = null;
  if (activeAudio === audio) activeAudio = null;
}

function cancelPendingAudio() {
  if (pendingAudio) disposeAudio(pendingAudio);
}

function createPadAudio(src) {
  const audio = new Audio(src);
  audio.preload = "auto";
  // Native looping remains on even during crossfades: it survives suspended JS timers.
  audio.loop = true;
  audio.gloryFadeGain = 0;
  audio.gloryFadeTargetGain = 1;
  try {
    audio.volume = 0;
    audio.gloryCanFade = audio.volume < 0.01;
  } catch (_) {
    audio.gloryCanFade = false;
  }
  if (!audio.gloryCanFade) audio.gloryFadeGain = 1;
  managedAudios.add(audio);
  return audio;
}

function recoverPadPlayback(audio) {
  if (activeAudio !== audio || !activePad || !managedAudios.has(audio) || audio.gloryIsFadingOut ||
      audio.gloryRecovering || pendingAudio || document.hidden) return;
  if (!audio.paused && !audio.ended && !audio.error) return;
  const now = performance.now();
  if (Number.isFinite(audio.gloryLastRecoveryAt) && now - audio.gloryLastRecoveryAt < 1500) return;
  audio.gloryLastRecoveryAt = now;
  audio.gloryRecovering = true;
  audio.loop = true;
  if (audio.ended) { try { audio.currentTime = 0; } catch (_) {} }
  if (audio.error) {
    // Reopen the clean packaged asset once if a browser/connection error occurred.
    if (audio.gloryReloaded) { audio.gloryRecovering = false; return; }
    audio.gloryReloaded = true;
    try { audio.load(); } catch (_) {}
  }
  // Do not resurrect a note that the user deliberately stopped or switched.
  audio.play().then(() => {
    audio.gloryRecovering = false;
    if (activeAudio !== audio || !activePad || !managedAudios.has(audio)) disposeAudio(audio);
  }).catch(() => { audio.gloryRecovering = false; });
}
function configureAudioLoop(audio, library) {
  clearAudioLoop(audio);
  audio.loop = true;
  audio.gloryLibrary = library;
  audio.gloryLastTime = audio.currentTime || 0;
  audio.gloryLoopAttempted = false;
  audio.gloryRecoveryHandler = () => recoverPadPlayback(audio);
  ["ended", "pause", "error", "canplay"].forEach(event => audio.addEventListener(event, audio.gloryRecoveryHandler));
  audio.gloryRecoveryTimer = window.setInterval(() => recoverPadPlayback(audio), 1800);
  // The packaged loop already contains a seamless tail-to-head crossfade.
  // Keep a single looping native media element, including iOS with fixed volume.
  if (library.bakedLoop) return;
  audio.gloryLoopHandler = () => scheduleSeamlessLoop(audio, library);
  if (audio.gloryCanFade) {
    ["loadedmetadata", "timeupdate", "playing", "ratechange"].forEach((event) => {
      audio.addEventListener(event, audio.gloryLoopHandler);
    });
  }
  scheduleSeamlessLoop(audio, library);
}

function scheduleSeamlessLoop(audio, library) {
  window.clearTimeout(audio.gloryLoopTimer);
  audio.gloryLoopTimer = null;
  if (
    activeAudio !== audio || !managedAudios.has(audio) || audio.gloryIsFadingOut ||
    pendingAudio || document.hidden || !audio.gloryCanFade || audio.paused
  ) return;

  const durationMs = audio.duration * 1000;
  const currentTime = audio.currentTime || 0;
  if (!Number.isFinite(durationMs) || durationMs <= 0) return;
  if (currentTime + 0.3 < audio.gloryLastTime) audio.gloryLoopAttempted = false;
  audio.gloryLastTime = currentTime;
  const rate = Math.max(audio.playbackRate || 1, 0.1);
  const remainingMs = (durationMs - currentTime * 1000) / rate;
  const crossfadeMs = Math.min(library.loopCrossfadeMs || DEFAULT_LOOP_CROSSFADE_MS, durationMs * 0.42 / rate);
  if (audio.gloryLoopAttempted || crossfadeMs < 1000) return;

  if (remainingMs > crossfadeMs + LOOP_START_GUARD_MS) {
    audio.gloryLoopTimer = window.setTimeout(
      () => scheduleSeamlessLoop(audio, library),
      Math.max(100, remainingMs - crossfadeMs - LOOP_START_GUARD_MS),
    );
    return;
  }
  // Too late for a clean handoff: let native looping carry the sound instead.
  if (remainingMs < 800) return;

  audio.gloryLoopAttempted = true;
  const epoch = playbackEpoch;
  const startedFrom = currentTime;
  const nextAudio = createPadAudio(audio.currentSrc || audio.src);
  nextAudio.gloryLoopSuccessor = true;
  pendingAudio = nextAudio;
  if (!nextAudio.gloryCanFade) {
    disposeAudio(nextAudio);
    return;
  }
  nextAudio.play().then(() => {
    if (
      epoch !== playbackEpoch || pendingAudio !== nextAudio || activeAudio !== audio ||
      document.hidden || !managedAudios.has(nextAudio) || audio.currentTime + 0.3 < startedFrom
    ) {
      disposeAudio(nextAudio);
      return;
    }
    const leftMs = (audio.duration - audio.currentTime) * 1000 / rate;
    if (leftMs < 650) {
      disposeAudio(nextAudio);
      return;
    }
    pendingAudio = null;
    activeAudio = nextAudio;
    const fadeMs = Math.min(crossfadeMs, leftMs - 100);
    fadeAudioTo(nextAudio, 1, fadeMs);
    fadeOutAndDispose(audio, fadeMs);
    configureAudioLoop(nextAudio, library);
  }).catch(() => disposeAudio(nextAudio));
}

function fadeOutAndDispose(audio, duration, shouldReset = true) {
  if (!audio) return;
  if (audio === pendingAudio || !audio.gloryCanFade || document.hidden || audio.paused) {
    disposeAudio(audio, shouldReset);
    return;
  }
  audio.gloryIsFadingOut = true;
  clearAudioLoop(audio);
  fadeAudioTo(audio, 0, duration, () => disposeAudio(audio, shouldReset));
}

function fadeOutAllManagedAudios(duration = STOP_FADE_MS) {
  [...managedAudios].forEach((audio) => fadeOutAndDispose(audio, duration));
}

function syncAudioVolume(audio) {
  if (!audio) return;
  const fadeGain = Number.isFinite(audio.gloryFadeGain) ? audio.gloryFadeGain : 1;
  try {
    audio.volume = clamp(fadeGain * masterGainValue(), 0, 1);
  } catch (_) {}
  if (!audio.gloryCanFade) audio.muted = masterGainValue() === 0;
}

function fadeAudioTo(audio, targetVolume, duration = AUDIO_FADE_IN_MS, onComplete) {
  if (!audio) return;
  clearAudioFade(audio);
  audio.gloryFadeTargetGain = clamp(targetVolume, 0, 1);
  if (!audio.gloryCanFade || document.hidden || duration <= 0) {
    audio.gloryFadeGain = audio.gloryFadeTargetGain;
    syncAudioVolume(audio);
    onComplete?.();
    return;
  }
  const startVolume = clamp(Number.isFinite(audio.gloryFadeGain) ? audio.gloryFadeGain : 1, 0, 1);
  const startedAt = performance.now();
  audio.gloryFadeTimer = window.setInterval(() => {
    const progress = Math.min((performance.now() - startedAt) / duration, 1);
    audio.gloryFadeGain = startVolume + (audio.gloryFadeTargetGain - startVolume) * smoothFade(progress);
    syncAudioVolume(audio);
    if (progress >= 1) {
      clearAudioFade(audio);
      onComplete?.();
    }
  }, AUDIO_FADE_FRAME_MS);
}

function fadeOutAudio(audio, shouldReset = true) {
  fadeOutAndDispose(audio, AUDIO_FADE_OUT_MS, shouldReset);
}

function settleBackgroundAudio() {
  // Backgrounded pages may throttle both fade and loop timers. Keep precisely
  // one native-looping source at its intended gain and let the OS play it.
  if (pendingAudio?.gloryLoopSuccessor) cancelPendingAudio();
  for (const audio of [...managedAudios]) {
    if (audio === pendingAudio) continue; // first requested source still starting
    if (audio !== activeAudio) {
      disposeAudio(audio);
      continue;
    }
    clearAudioFade(audio);
    window.clearTimeout(audio.gloryLoopTimer);
    audio.gloryLoopTimer = null;
    audio.gloryFadeGain = 1;
    syncAudioVolume(audio);
    audio.loop = true;
  }
}

function lockDarkTheme() {
  document.documentElement.dataset.theme = "dark";
  localStorage.removeItem("gloryPadThemeV1");
  localStorage.removeItem("wpPadsThemeV2");
}

function showHome() {
  stopCurrentPad();
  stopTuner();
  homeScreen.classList.remove("is-hidden");
  padsScreen.classList.add("is-hidden");
  window.clearTimeout(splashTimer);
  splashTimer = window.setTimeout(() => showPads("live"), SPLASH_DURATION_MS);
}

function showPads(view = "live") {
  window.clearTimeout(splashTimer);
  homeScreen.classList.add("is-hidden");
  padsScreen.classList.remove("is-hidden");
  setView(view);
}

function setView(view) {
  const isLive = view === "live";
  const isSounds = view === "sounds";
  const isTuner = view === "tuner";
  currentView = view;

  if (isTuner) {
    stopCurrentPad();
    setAudioSessionType("play-and-record");
    startTuner();
  } else {
    stopTuner();
    setAudioSessionType("playback");
  }

  liveView.classList.toggle("is-hidden", !isLive);
  soundsView.classList.toggle("is-hidden", !isSounds);
  tunerView.classList.toggle("is-hidden", !isTuner);
  phoneShell?.classList.toggle("is-sounds-active", isSounds);
  soundsSearchPanel?.classList.toggle("is-open", isSounds && Boolean(soundSearchQuery));

  modeTabs.forEach((button) => {
    button.classList.toggle("is-active", button.dataset.view === view);
  });
}

function renderInstrumentOptions() {
  if (!instrumentSelect || !window.GloryPadTunerCore) return;

  instrumentSelect.innerHTML = window.GloryPadTunerCore.instruments
    .map((instrument) => {
      const suffix = instrument.available ? "" : ` - ${t("comingSoon")}`;
      return `<option value="${instrument.id}" ${instrument.available ? "" : "disabled"}>${instrument.name}${suffix}</option>`;
    })
    .join("");

  instrumentSelect.value = currentInstrument?.id || "guitar-standard";
  renderInstrumentCards();
}

function renderInstrumentCards() {
  if (!instrumentCards || !window.GloryPadTunerCore) return;

  const instruments = window.GloryPadTunerCore.instruments;
  const activeIndex = Math.max(0, instruments.findIndex((instrument) => instrument.id === currentInstrument?.id));
  const visibleInstruments = isInstrumentCarouselOpen
    ? [-2, -1, 0, 1, 2].map((offset) => ({
        offset,
        instrument: instruments[(activeIndex + offset + instruments.length) % instruments.length],
      }))
    : [{ offset: 0, instrument: currentInstrument || instruments[0] }];

  instrumentCards.classList.toggle("is-open", isInstrumentCarouselOpen);
  instrumentCards.innerHTML = visibleInstruments
    .map(({ instrument, offset }) => {
      const isSelected = currentInstrument?.id === instrument.id;
      return `
        <button
          class="instrument-card ${isSelected ? "is-selected" : ""}"
          type="button"
          data-instrument-id="${instrument.id}"
          data-carousel-offset="${offset}"
          ${instrument.available ? "" : "disabled"}
          aria-pressed="${String(isSelected)}"
          aria-expanded="${String(isSelected && isInstrumentCarouselOpen)}"
        >
          <span class="instrument-card-copy">
            <strong>${instrument.name}</strong>
            <small>${instrument.available ? "Standard" : t("comingSoon")}</small>
          </span>
        </button>
      `;
    })
    .join("");
}

function renderTunerStrings() {
  if (!tunerStrings || !currentInstrument) return;
  tunerStrings.innerHTML = "";
}

function renderChromaticNotes() {
  if (!chromaticNotesElement) return;

  chromaticNotesElement.innerHTML = CHROMATIC_NOTES.map(
    (note) => `
      <span class="chromatic-note" data-note="${note}">
        ${note}
      </span>
    `,
  ).join("");
  chromaticNotesElement.style.setProperty("--active-note-index", "0");
}

function getTuningHint(status, cents, isReliable) {
  if (!isReliable) return t("playString");
  if (Math.abs(cents) <= TUNER_IN_TUNE_CENTS) return t("inTuneHint");
  if (cents <= -35) return currentLanguage === "en" ? "Very flat" : "Muito grave";
  if (cents < -TUNER_IN_TUNE_CENTS) return t("flatHint");
  if (cents >= 35) return currentLanguage === "en" ? "Very sharp" : "Muito agudo";
  if (cents > TUNER_IN_TUNE_CENTS) return t("sharpHint");
  return currentLanguage === "en" ? "Almost there" : "Quase lá";
}

function updateChromaticNotes(activeNote, isReliable) {
  if (!chromaticNotesElement) return;

  const activeIndex = CHROMATIC_NOTES.indexOf(activeNote);
  chromaticNotesElement.classList.toggle("has-active-note", isReliable && activeIndex >= 0);
  if (activeIndex >= 0) chromaticNotesElement.style.setProperty("--active-note-index", String(activeIndex));

  chromaticNotesElement.querySelectorAll(".chromatic-note").forEach((element) => {
    element.classList.toggle("is-active", isReliable && element.dataset.note === activeNote);
  });
}

function getTunerController() {
  if (!tunerController && window.GloryPadTunerAudio && currentInstrument) {
    tunerController = new window.GloryPadTunerAudio.TunerController({
      engine: new window.GloryPadTunerAudio.TunerEngine(currentInstrument),
      onState: (state) => {
        tunerState = state;
      },
    });
  }

  return tunerController;
}

async function startTuner() {
  if (!window.GloryPadTunerAudio || !window.GloryPadTunerCore) return;

  tunerStatusDot?.classList.add("is-listening");
  tunerState = tunerState || getTunerController()?.engine.getState();
  startTunerRenderLoop();

  try {
    await getTunerController().start();
  } catch (error) {
    tunerStatusDot?.classList.remove("is-listening");
    tunerState = {
      reliable: false,
      status: "NO_SIGNAL",
      message: t("tunerMicError"),
      note: "--",
      noteLabel: "",
      displayCents: 0,
      cents: 0,
      frequencyHz: null,
      stringNumber: null,
    };
    updateTunerUi(tunerState);
  }
}

async function stopTuner() {
  if (tunerFrame) {
    window.cancelAnimationFrame(tunerFrame);
    tunerFrame = null;
  }

  tunerStatusDot?.classList.remove("is-listening");

  if (tunerController) {
    await tunerController.stop();
  }
}

function startTunerRenderLoop() {
  if (tunerFrame) return;

  const render = () => {
    updateTunerUi(tunerState || getTunerController()?.engine.getState());
    tunerFrame = window.requestAnimationFrame(render);
  };

  tunerFrame = window.requestAnimationFrame(render);
}

function updateTunerUi(state) {
  if (!state || !tunerStage) return;

  const isReliable = Boolean(state.reliable);
  const status = state.status || "NO_SIGNAL";
  const cents = Number.isFinite(state.cents) ? Math.round(state.cents) : 0;
  const displayCents = Number.isFinite(state.displayCents) ? state.displayCents : 0;
  const hint = getTuningHint(status, cents, isReliable);
  const needleAngle = (Math.max(TUNER_MIN_CENTS, Math.min(TUNER_MAX_CENTS, displayCents)) / TUNER_MAX_CENTS) * TUNER_MAX_NEEDLE_ANGLE;

  tunerStage.classList.toggle("is-flat", status === "FLAT");
  tunerStage.classList.toggle("is-sharp", status === "SHARP");
  tunerStage.classList.toggle("is-in-tune", status === "IN_TUNE");
  tunerStage.classList.toggle("has-signal", isReliable);
  tunerStatusDot?.classList.toggle("is-locked", status === "IN_TUNE");
  tunerPrompt.textContent = hint;
  tunerNote.textContent = isReliable ? state.note : "--";
  tunerNoteDetail.textContent = isReliable && Number.isFinite(state.octave) ? state.octave : "";
  tunerFrequency.textContent = isReliable && Number.isFinite(state.frequencyHz) ? `${state.frequencyHz.toFixed(1)} Hz` : "-- Hz";
  tunerCents.textContent = isReliable ? `${cents > 0 ? "+" : ""}${cents} cents` : "0 cents";
  tunerNeedle.style.transform = `rotate(${needleAngle}deg)`;
  updateChromaticNotes(state.note, isReliable);

  document.querySelectorAll(".tuner-string").forEach((element) => {
    const isActiveString = isReliable && Number(element.dataset.stringNumber) === state.stringNumber;
    element.classList.toggle("is-active", isActiveString);
    element.classList.toggle("is-in-tune", isActiveString && status === "IN_TUNE");
    element.classList.toggle("is-out-tune", isActiveString && status !== "IN_TUNE");
  });

  instrumentCards?.style.setProperty("--active-tuner-state", status === "IN_TUNE" ? "var(--tuner-lock)" : "var(--tuner-alert)");
}

function renderToneOptions() {
  toneSelect.innerHTML = pads
    .map((pad, index) => `<option value="${index}">${pad.label}/${pad.relative}</option>`)
    .join("");
}

function renderPads() {
  padsGrid.innerHTML = pads
    .map(
      (pad, index) => `
        <button class="pad" type="button" data-index="${index}" aria-pressed="false">
          <span class="pad-light" aria-hidden="true"></span>
          <span class="pad-note">
            <strong>${pad.label}</strong>
            <span>${pad.relative}</span>
          </span>
        </button>
      `,
    )
    .join("");
}

function getLibraryDisplayName(library) {
  return libraryNames[library.id]?.[currentLanguage] || library.name;
}

function getCollectionMeta(library) {
  return soundCollectionMeta[library.id] || {
    number: String(padLibraries.indexOf(library) + 1).padStart(2, "0"),
    categories: ["pads"],
    tags: [library.name.toLowerCase()],
    isFavorite: false,
  };
}

function getVisibleLibraries() {
  const query = soundSearchQuery.trim().toLowerCase();

  return padLibraries.filter((library) => {
    const meta = getCollectionMeta(library);
    const categoryMatches =
      currentSoundCategory === "all" ||
      (currentSoundCategory === "favorites" ? favoriteLibraries.has(library.id) : meta.categories.includes(currentSoundCategory));

    if (!categoryMatches) return false;
    if (!query) return true;

    const searchableText = [
      getLibraryDisplayName(library),
      library.name,
      meta.number,
      ...meta.categories,
      ...meta.tags,
      "pad collection",
    ]
      .join(" ")
      .toLowerCase();

    return searchableText.includes(query);
  });
}

function renderSoundCategories() {
  if (!soundCategoryList) return;

  soundCategoryList.innerHTML = soundCategories
    .map((category) => {
      const isSelected = currentSoundCategory === category.id;
      return `
        <button class="sound-category ${isSelected ? "is-selected" : ""}" type="button" data-sound-category="${category.id}" aria-pressed="${String(isSelected)}">
          <span class="sound-category-icon sound-category-icon-${category.icon}" aria-hidden="true"></span>
          <span>${category.labels[currentLanguage] || category.labels.en}</span>
        </button>
      `;
    })
    .join("");
}

function renderLibraries() {
  const visibleLibraries = getVisibleLibraries();

  if (!visibleLibraries.length) {
    libraryList.innerHTML = `<p class="empty-collections">${t("noCollections")}</p>`;
    updateLibraryUi();
    return;
  }

  libraryList.innerHTML = visibleLibraries
    .map(
      (library) => {
        const meta = getCollectionMeta(library);
        return `
        <div class="library-item">
          <button class="library-row" type="button" data-library-id="${library.id}" aria-pressed="${library.id === currentLibrary.id}">
            <span class="library-index" aria-hidden="true">${meta.number}</span>
            <span class="library-copy">
              <strong>${getLibraryDisplayName(library)}</strong>
              <small>${currentLanguage === "en" ? "12 continuous keys" : "12 tonalidades contínuas"}</small>
            </span>
            <span class="library-state" aria-hidden="true"></span>
          </button>
          <button class="favorite-button" type="button" data-favorite-id="${library.id}" aria-pressed="${favoriteLibraries.has(library.id)}" aria-label="${currentLanguage === "en" ? "Favorite" : "Favoritar"} ${getLibraryDisplayName(library)}"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3.2l2.75 5.58 6.16.9-4.46 4.34 1.05 6.13L12 17.26l-5.5 2.89 1.05-6.13L3.1 9.68l6.15-.9z"/></svg></button>
        </div>
      `;
      },
    )
    .join("");
  updateLibraryUi();
}

function updateLibraryUi() {
  miniLibraryName.textContent = libraryNames[currentLibrary.id]?.[currentLanguage] || currentLibrary.name;

  document.querySelectorAll("[data-library-id]").forEach((button) => {
    const isSelected = button.dataset.libraryId === currentLibrary.id;
    button.classList.toggle("is-selected", isSelected);
    button.setAttribute("aria-pressed", String(isSelected));
  });
}

function setActivePad(nextPad) {
  document.querySelectorAll(".pad").forEach((button) => {
    const isActive = nextPad && Number(button.dataset.index) === pads.indexOf(nextPad);
    button.classList.toggle("is-active", Boolean(isActive));
    button.setAttribute("aria-pressed", String(Boolean(isActive)));
  });

  activeNote.textContent = nextPad ? `${nextPad.label}/${nextPad.relative}` : t("none");
  pulseRing.classList.toggle("is-on", Boolean(nextPad));
  if (nextPad) toneSelect.value = String(pads.indexOf(nextPad));
  activePad = nextPad;
}

function stopSynth() {
  if (!synthNodes) return;

  const { gain, oscillators } = synthNodes;
  const now = audioContext.currentTime;
  gain.gain.cancelScheduledValues(now);
  gain.gain.setTargetAtTime(0, now, 0.08);
  oscillators.forEach((oscillator) => oscillator.stop(now + 0.35));
  synthNodes = null;
}

function stopCurrentPad() {
  playbackEpoch += 1;
  stopNativePad(typeof currentView !== "undefined" && currentView === "tuner");
  cancelPendingAudio();
  fadeOutAllManagedAudios();
  activeAudio = null;
  stopSynth();
  setActivePad(null);
}

function ensureAudioContext() {
  if (!audioContext) {
    const AudioContextConstructor = window.AudioContext || window.webkitAudioContext;
    audioContext = new AudioContextConstructor();
  }

  if (audioContext.state === "suspended") {
    audioContext.resume();
  }
}

function playSynthPad(pad) {
  ensureAudioContext();

  const now = audioContext.currentTime;
  const gain = audioContext.createGain();
  const filter = audioContext.createBiquadFilter();
  const frequencies = [pad.frequency, pad.frequency * 1.25, pad.frequency * 1.5];

  filter.type = "lowpass";
  filter.frequency.value = 900;
  filter.Q.value = 0.7;

  gain.gain.setValueAtTime(0, now);
  gain.gain.linearRampToValueAtTime(masterGainValue() * 0.34, now + 0.5);

  filter.connect(gain);
  gain.connect(audioContext.destination);

  const oscillators = frequencies.map((frequency, index) => {
    const oscillator = audioContext.createOscillator();
    oscillator.type = index === 0 ? "sine" : "triangle";
    oscillator.frequency.value = frequency / 2;
    oscillator.detune.value = index * 4;
    oscillator.connect(filter);
    oscillator.start(now);
    return oscillator;
  });

  synthNodes = { gain, oscillators };
}

function updateVolume(event) {
  masterVolume = clamp(Number(event?.currentTarget?.value ?? volumeSlider?.value ?? liveVolumeSlider?.value) / 100, 0, 1);
  syncVolumeSliders();
  localStorage.setItem("gloryPadMasterVolume", String(masterVolume));
  if (nativePadActive) getNativePadBridge()?.setVolume({ epoch: playbackEpoch, volume: masterVolume }).catch(() => {});

  [...managedAudios].forEach((audio) => {
    syncAudioVolume(audio);
  });

  if (synthNodes) {
    synthNodes.gain.gain.setTargetAtTime(masterGainValue() * 0.34, audioContext.currentTime, 0.08);
  }
}

function playPad(pad, force = false) {
  if (!pad || (!force && activePad === pad)) {
    if (pad) stopCurrentPad();
    return;
  }
  const epoch = ++playbackEpoch;
  cancelPendingAudio();
  // Do not accumulate long tails when the player taps several notes quickly.
  for (const audio of [...managedAudios]) {
    // A fading source keeps its remaining smooth tail even if the user
    // immediately chooses a third pad; only stale unowned sources are removed.
    if (audio !== activeAudio && !audio.gloryIsFadingOut) disposeAudio(audio);
  }

  const outgoingAudio = activeAudio;
  if (outgoingAudio) clearAudioLoop(outgoingAudio);
  const library = currentLibrary;
  setActivePad(pad);
  setAudioSessionType("playback");

  function fallback() {
    if (epoch !== playbackEpoch || activePad !== pad) return;
    if (outgoingAudio) fadeOutAudio(outgoingAudio);
    activeAudio = null;
    stopSynth();
    playSynthPad(pad);
  }

  const file = pad.files[library.id];
  if (!file) {
    fallback();
    return;
  }

  const nativeBridge = getNativePadBridge();
  if (nativeBridge && library.bakedLoop) {
    const transitionMs = (nativePadActive || outgoingAudio) ? AUDIO_FADE_OUT_MS : AUDIO_FADE_IN_MS;
    nativePadActive = true;
    clearNativeRecovery();
    // Swift controls the real gain rather than relying on WKWebView volume.
    nativeBridge.playPad({
      path: `${library.folder}/${file}`, epoch, volume: masterVolume,
      fadeMs: transitionMs
    }).then(() => {
      if (epoch !== playbackEpoch || !nativePadActive) return;
      if (outgoingAudio && managedAudios.has(outgoingAudio)) fadeOutAudio(outgoingAudio);
      activeAudio = null;
      stopSynth();
      clearNativeRecovery();
      nativeRecoveryTimer = window.setInterval(recoverNativePad, 1800);
    }).catch(() => {
      if (epoch !== playbackEpoch) return;
      // If bundled native playback failed, stop it before the established web fallback.
      nativeBridge.stopPad({ epoch, fadeMs: 0 }).catch(() => {}).finally(() => {
        if (epoch !== playbackEpoch) return;
        nativePadActive = false;
        nativePadUnavailable = true;
        playPad(pad, true);
      });
    });
    return;
  }

  const audio = createPadAudio(`${library.folder}/${encodeURIComponent(file)}`);
  // Where volume writes aren't supported (some iOS WebViews), avoid audible
  // double playback: stop the old source before starting the native loop.
  if (outgoingAudio && !audio.gloryCanFade) disposeAudio(outgoingAudio);
  pendingAudio = audio;
  syncAudioVolume(audio);
  audio.play().then(() => {
    if (epoch !== playbackEpoch || pendingAudio !== audio || activePad !== pad) {
      disposeAudio(audio);
      return;
    }
    pendingAudio = null;
    activeAudio = audio;
    stopSynth();
    fadeAudioTo(audio, 1, outgoingAudio ? AUDIO_FADE_OUT_MS : AUDIO_FADE_IN_MS);
    if (outgoingAudio && managedAudios.has(outgoingAudio)) fadeOutAudio(outgoingAudio);
    configureAudioLoop(audio, library);
  }).catch(() => {
    disposeAudio(audio);
    fallback();
  });
}

function selectLibrary(libraryId) {
  const nextLibrary = padLibraries.find((library) => library.id === libraryId) || padLibraries[0];
  if (nextLibrary === currentLibrary) return;
  const playingPad = activePad;
  currentLibrary = nextLibrary;
  updateLibraryUi();
  if (playingPad) playPad(playingPad, true);
}

function applyLanguage(language) {
  currentLanguage = translations[language] ? language : "pt-BR";
  document.documentElement.lang = currentLanguage;
  localStorage.setItem("gloryPadLanguage", currentLanguage);
  languageSelect.value = currentLanguage;

  document.querySelectorAll("[data-i18n]").forEach((element) => {
    element.textContent = t(element.dataset.i18n);
  });

  document.querySelectorAll("[data-i18n-aria]").forEach((element) => {
    element.setAttribute("aria-label", t(element.dataset.i18nAria));
  });

  document.querySelectorAll("[data-i18n-placeholder]").forEach((element) => {
    element.setAttribute("placeholder", t(element.dataset.i18nPlaceholder));
  });

  renderSoundCategories();
  renderLibraries();
  renderInstrumentOptions();
  renderChromaticNotes();
  setActivePad(activePad);
  updateTunerUi(tunerState || getTunerController()?.engine.getState());
}

renderPads();
renderToneOptions();
renderSoundCategories();
renderLibraries();
renderInstrumentOptions();
renderTunerStrings();
renderChromaticNotes();
lockDarkTheme();
applyLanguage(currentLanguage);
splashTimer = window.setTimeout(() => showPads("live"), SPLASH_DURATION_MS);

padsGrid.addEventListener("click", (event) => {
  const button = event.target.closest(".pad");
  if (!button) return;
  playPad(pads[Number(button.dataset.index)]);
});

libraryList.addEventListener("click", (event) => {
  const favoriteButton = event.target.closest("[data-favorite-id]");
  if (favoriteButton) {
    const id = favoriteButton.dataset.favoriteId;
    if (favoriteLibraries.has(id)) favoriteLibraries.delete(id);
    else favoriteLibraries.add(id);
    try { localStorage.setItem("gloryPadFavoriteLibraries", JSON.stringify([...favoriteLibraries])); } catch (_) {}
    renderLibraries();
    return;
  }
  const button = event.target.closest("[data-library-id]");
  if (!button) return;
  selectLibrary(button.dataset.libraryId);
});

soundCategoryList?.addEventListener("click", (event) => {
  const button = event.target.closest("[data-sound-category]");
  if (!button) return;
  currentSoundCategory = button.dataset.soundCategory;
  renderSoundCategories();
  renderLibraries();
});

soundsSearchButton?.addEventListener("click", () => {
  const shouldOpen = !soundsSearchPanel?.classList.contains("is-open");
  soundsSearchPanel?.classList.toggle("is-open", shouldOpen);
  if (shouldOpen) {
    soundsSearchInput?.focus();
  } else {
    soundSearchQuery = "";
    if (soundsSearchInput) soundsSearchInput.value = "";
    renderLibraries();
  }
});

soundsSearchInput?.addEventListener("input", () => {
  soundSearchQuery = soundsSearchInput.value;
  renderLibraries();
});

soundsSearchInput?.addEventListener("keydown", (event) => {
  if (event.key !== "Escape") return;
  soundSearchQuery = "";
  soundsSearchInput.value = "";
  soundsSearchPanel?.classList.remove("is-open");
  renderLibraries();
});

modeTabs.forEach((button) => {
  button.addEventListener("click", () => setView(button.dataset.view));
});

homeConfigButton?.addEventListener("click", () => showPads("sounds"));
homeButton?.addEventListener("click", showHome);
topHomeButton.addEventListener("click", showHome);
settingsButton?.addEventListener("click", () => showPads("sounds"));
backToLiveButton.addEventListener("click", () => setView("live"));
volumeSlider?.addEventListener("input", updateVolume);
liveVolumeSlider?.addEventListener("input", updateVolume);
languageSelect.addEventListener("change", () => applyLanguage(languageSelect.value));
instrumentSelect?.addEventListener("change", () => {
  const nextInstrument = window.GloryPadTunerCore?.instruments.find((instrument) => instrument.id === instrumentSelect.value);
  if (!nextInstrument?.available) {
    instrumentSelect.value = currentInstrument?.id || "guitar-standard";
    return;
  }

  currentInstrument = nextInstrument;
  isInstrumentCarouselOpen = false;
  getTunerController()?.setInstrument(currentInstrument);
  renderInstrumentCards();
  renderTunerStrings();
  updateTunerUi(getTunerController()?.engine.getState());
});

instrumentCards?.addEventListener("click", (event) => {
  const button = event.target.closest("[data-instrument-id]");
  if (!button) return;
  if (button.classList.contains("is-selected")) {
    isInstrumentCarouselOpen = !isInstrumentCarouselOpen;
    renderInstrumentCards();
    return;
  }
  if (button.disabled) return;
  instrumentSelect.value = button.dataset.instrumentId;
  instrumentSelect.dispatchEvent(new Event("change"));
});

document.addEventListener("visibilitychange", () => {
  if (document.hidden) {
    settleBackgroundAudio();
    stopTuner();
  } else {
    recoverNativePad();
    if (activeAudio?.gloryLibrary) { configureAudioLoop(activeAudio, activeAudio.gloryLibrary); recoverPadPlayback(activeAudio); }
    if (currentView === "tuner") startTuner();
  }
});

toneSelect.addEventListener("change", () => {
  playPad(pads[Number(toneSelect.value)]);
  setView("live");
});

