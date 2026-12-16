// The progressive alarm, made in the browser with Web Audio: there are no audio files. It is a sketch of
// the idea (a calm vibration, then soft sounds, then a fuller but still calm pattern) in four moods,
// not the final NOCTIS sounds. js/home.js loads this the first time "Hear it build" is pressed and
// calls update(p) every frame with the same 0-to-1 progress that drives the bars.

export function createAlarmSound() {
  const AC = window.AudioContext || window.webkitAudioContext;
  if (!AC) return null;
  const ctx = new AC();

  // everything meets at `out`, behind a gentle compressor, so it can never blast
  const out = ctx.createGain(); out.gain.value = 0;
  const comp = ctx.createDynamicsCompressor(); comp.threshold.value = -20; comp.ratio.value = 5;
  out.connect(comp); comp.connect(ctx.destination);
  // notes go through `bus`, which has a little room around it (a soft, damped echo)
  const bus = ctx.createGain(); bus.connect(out);
  const delay = ctx.createDelay(1); delay.delayTime.value = .33;
  const damp = ctx.createBiquadFilter(); damp.type = 'lowpass'; damp.frequency.value = 2200;
  const fb = ctx.createGain(); fb.gain.value = .32;
  const wet = ctx.createGain(); wet.gain.value = .28;
  bus.connect(delay); delay.connect(damp); damp.connect(fb); fb.connect(delay); damp.connect(wet); wet.connect(out);

  const noise = ctx.createBuffer(1, ctx.sampleRate * 2, ctx.sampleRate);
  { const d = noise.getChannelData(0); for (let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1; }

  let theme = 'sunrise', playing = false, lastP = 0, nextNote = 0, nextBuzz = 0, n = 0, bed = null;

  function tone(f, t, peak, attack, release, type = 'sine', glide = 0) {
    const o = ctx.createOscillator(), g = ctx.createGain();
    o.type = type; o.frequency.setValueAtTime(f, t);
    if (glide) o.frequency.exponentialRampToValueAtTime(f * glide, t + attack + release * .6);
    g.gain.setValueAtTime(.0001, t);
    g.gain.linearRampToValueAtTime(peak, t + attack);
    g.gain.exponentialRampToValueAtTime(.0001, t + attack + release);
    o.connect(g); g.connect(bus); o.start(t); o.stop(t + attack + release + .05);
  }

  // the vibration: two short, low pulses (and a real one, on phones that can)
  function buzz(t, vol) {
    for (const dt of [0, .27]) { tone(86, t + dt, vol, .03, .17); tone(172, t + dt, vol * .4, .03, .15, 'triangle'); }
    try { navigator.vibrate?.([110, 160, 110]); } catch { /* not allowed here */ }
  }

  // a bed of filtered noise under two of the moods: leaves for the forest, waves for the ocean
  function stopBed() { if (!bed) return; try { bed.src.stop(); } catch { /* never started */ } bed.g.disconnect(); bed = null; }
  function startBed() {
    stopBed();
    if (theme !== 'forest' && theme !== 'ocean') return;
    const src = ctx.createBufferSource(), f = ctx.createBiquadFilter(), g = ctx.createGain();
    src.buffer = noise; src.loop = true; g.gain.value = 0;
    if (theme === 'forest') { f.type = 'bandpass'; f.frequency.value = 2600; f.Q.value = .5; }
    else { f.type = 'lowpass'; f.frequency.value = 400; f.Q.value = .3; }
    src.connect(f); f.connect(g); g.connect(out); src.start();
    bed = { src, f, g };
  }

  // one note (or one small figure) in the current mood; returns how long to wait before the next
  const VOICES = {
    // warm, round bells climbing a major scale, like light coming up
    sunrise(t, full) {
      const f = [261.63, 329.63, 392, 440, 523.25, 659.25][[0, 2, 1, 3, 2, 4, 3, 5][n % 8]];
      tone(f, t, .22, .12, 1.9); tone(f * 2, t, .05, .2, 1.4);
      if (full) tone(f * 1.5, t + .03, .1, .15, 1.6);
      return full ? .5 : .95;
    },
    // leaves, a few birds, and a soft wooden note underneath
    forest(t, full) {
      const birds = 2 + (Math.random() * 2 | 0), f0 = 2300 + Math.random() * 1500;
      for (let i = 0; i < birds; i++) tone(f0 * (1 + i * .04), t + i * .13, .07, .012, .12, 'sine', 1.28);
      tone([196, 220, 293.66, 329.63][n % 4], t, .16, .012, .9);
      return full ? .55 + Math.random() * .3 : 1.1 + Math.random() * .5;
    },
    // slow, deep notes that roll in with the waves
    ocean(t, full) {
      const f = [130.81, 164.81, 196, 246.94][n % 4];
      tone(f, t, .2, .6, 2.4); tone(f * 2, t, .05, .8, 2);
      return full ? 1.1 : 1.9;
    },
    // quiet and clean, one note at a time
    piano(t, full) {
      const scale = [220, 261.63, 329.63, 392, 440, 523.25, 659.25, 783.99];
      const f = full ? scale[[0, 2, 4, 6, 5, 4, 2, 3][n % 8]] : scale[[0, 2, 4, 3][n % 4]];
      tone(f, t, .3, .008, 1.5, 'triangle'); tone(f * 2, t, .07, .006, .9); tone(f * 3, t, .025, .005, .5);
      return full ? .36 : .72;
    },
  };

  return {
    get playing() { return playing; },
    start(mood) {
      theme = mood || theme; playing = true; n = 0;
      ctx.resume();
      nextNote = nextBuzz = ctx.currentTime + .05;
      startBed();
    },
    stop() {
      playing = false;
      out.gain.cancelScheduledValues(ctx.currentTime);
      out.gain.setTargetAtTime(0, ctx.currentTime, .08);
      try { navigator.vibrate?.(0); } catch { /* nothing to cancel */ }
      setTimeout(() => { if (!playing) { stopBed(); ctx.suspend(); } }, 600);
    },
    setTheme(mood) { theme = mood; n = 0; if (playing) startBed(); },
    // p: 0 to 1 through the build-up; 1 is "awake", where the last notes ring out
    update(p) {
      if (!playing) return;
      const t = ctx.currentTime, stage = Math.min(2, Math.floor(p * 3));
      if (p < lastP - .2) { n = 0; nextNote = nextBuzz = t; } // the build-up began again
      lastP = p;
      out.gain.setTargetAtTime(p >= 1 ? .45 : .16 + .5 * p, t, .25);
      if (bed) {
        if (theme === 'forest') bed.g.gain.setTargetAtTime(stage ? .02 + .07 * p : .008, t, .4);
        else {
          const swell = Math.pow(Math.sin(t * .7), 2);
          bed.g.gain.setTargetAtTime((.05 + .3 * p) * (.4 + .6 * swell), t, .3);
          bed.f.frequency.setTargetAtTime(300 + 900 * swell * (.4 + .6 * p), t, .3);
        }
      }
      if (p >= 1) return;
      if (t >= nextBuzz) { buzz(t + .02, [.5, .28, .14][stage]); nextBuzz = t + 1.5; }
      if (stage >= 1 && t >= nextNote) { nextNote = t + VOICES[theme](t + .03, stage === 2); n++; }
    },
  };
}
