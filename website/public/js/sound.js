// A compressed example, not a clock recording. Start only on a button press:
// no autoplay, network, microphone or vibration. A fresh context per run lets
// Stop cancel every scheduled note, even if the audio device is still waking.
export function initChimeDemo(panel) {
  const Audio = window.AudioContext || window.webkitAudioContext;
  if (!panel || !Audio) return;
  const button = panel.querySelector('button');
  const note = panel.querySelector('[role="status"]');
  const idle = button.textContent, hint = note.textContent;
  let active;

  function stop() {
    if (!active) return;
    const { ctx, timer } = active;
    active = null;
    clearTimeout(timer);
    button.textContent = idle;
    ctx.close().catch(() => {});
  }

  async function play() {
    if (active) return stop();
    note.textContent = hint;
    let run;
    try {
      const ctx = new Audio();
      run = active = { ctx, timer: setTimeout(stop, 10000) };
      button.textContent = 'Stop example';
      await ctx.resume();
      if (run !== active) return;

      // The original warm chime: a quiet major figure, then an extra harmony.
      // Schedule against the audio clock rather than relying on frame rate.
      const start = ctx.currentTime + .03;
      const scale = [261.63, 329.63, 392, 440, 523.25, 659.25];
      function tone(frequency, t, level) {
        const osc = ctx.createOscillator(), gain = ctx.createGain();
        osc.frequency.value = frequency;
        gain.gain.setValueAtTime(0, t);
        gain.gain.linearRampToValueAtTime(level, t + .1);
        gain.gain.exponentialRampToValueAtTime(.0001, t + 1.42);
        osc.connect(gain);
        gain.connect(ctx.destination);
        osc.start(t);
        osc.stop(t + 1.45);
      }
      [0, 2, 1, 3, 2, 4, 3, 5, 4, 2].forEach((step, i) => {
        const t = start + i * .72, f = scale[step], level = .028 + i * .008;
        tone(f, t, level);
        tone(2 * f, t, level * .17);
        if (i >= 5) tone(1.5 * f, t, level * .32);
      });
      clearTimeout(run.timer);
      run.timer = setTimeout(stop, 8000);
    } catch {
      if (run && active !== run) return;
      stop();
      note.textContent = 'Couldn’t start the example. Check your audio settings and try again.';
    }
  }

  button.addEventListener('click', play);
  document.addEventListener('visibilitychange', () => { if (document.hidden) stop(); });
  window.addEventListener('pagehide', stop);
  panel.hidden = false;
}
