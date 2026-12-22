// The score is built locally, only from a Sound button gesture.
const sound = (() => {
  let context, output, voices, shutter, sleep;
  let enabled = false, stage = -1;

  function build(ctx) {
    output = ctx.createGain();
    output.gain.value = 0;
    output.connect(ctx.destination);

    // Crossfade sustained notes above D, keeping common tones between scenes.
    const wave = ctx.createPeriodicWave(new Float32Array(5), new Float32Array([0, 1, .34, .09, .04]));
    voices = [
      [110.00, '000011'], [123.47, '010100'], [146.83, '111111'],
      [164.81, '000110'], [196.00, '001100'], [220.23, '111011'],
      [293.37, '101101'], [329.63, '100010'], [369.99, '011001']
    ].map(([hz, score]) => {
      const tone = ctx.createOscillator(), level = ctx.createGain();
      level.gain.value = 0;
      tone.setPeriodicWave(wave);
      tone.frequency.value = hz;
      tone.connect(level).connect(output);
      tone.start();
      return {level: level.gain, score, amplitude: .013 * 146.83 / hz};
    });

    // A motor with a soft 24 Hz flutter. The same noise feeds the shutter.
    const noise = ctx.createBufferSource();
    noise.buffer = ctx.createBuffer(1, ctx.sampleRate * 4, ctx.sampleRate);
    const samples = noise.buffer.getChannelData(0);
    for (let i = 0; i < samples.length; i++) samples[i] = Math.random() * 2 - 1;
    noise.loop = true;
    function filtered(type, hz, volume) {
      const filter = ctx.createBiquadFilter(), level = ctx.createGain();
      filter.type = type;
      filter.frequency.value = hz;
      level.gain.value = volume;
      noise.connect(filter).connect(level).connect(output);
      return level.gain;
    }
    const motor = filtered('lowpass', 440, .095);
    shutter = filtered('bandpass', 1250, 0);
    const flutter = ctx.createOscillator(), depth = ctx.createGain();
    flutter.frequency.value = 24;
    depth.gain.value = .027;
    flutter.connect(depth).connect(motor);
    flutter.start();
    noise.start();
  }

  function quiet() {
    if (!context || sleep) return;
    stage = -1;
    output.gain.setTargetAtTime(0, context.currentTime, .035);
    sleep = setTimeout(() => context.suspend().catch(() => {}), 300);
  }

  return {
    async enable() {
      try {
        if (!context) {
          context = new (window.AudioContext || window.webkitAudioContext)();
          build(context);
        }
        clearTimeout(sleep);
        sleep = null;
        await context.resume();
        enabled = context.state === 'running';
        return enabled;
      } catch {
        return false;
      }
    },

    mute() {
      enabled = false;
      quiet();
    },

    update(time, playing) {
      if (!enabled) return;
      if (!playing || document.hidden) return quiet();
      const next = Math.floor(time / 10) % 6;
      if (next === stage) return;
      const now = context.currentTime;
      if (stage < 0) {
        clearTimeout(sleep);
        sleep = null;
        if (context.state !== 'running') context.resume().catch(() => {});
        output.gain.setTargetAtTime(1, now, .35);
      } else if (next === (stage + 1) % 6 && time % 10 < .25) {
        // Two damped clicks at a frame change. Stay quiet when seeking.
        shutter.cancelScheduledValues(now);
        for (const [offset, peak] of [[0, .16], [.061, .095]]) {
          const t = now + offset;
          shutter.setValueAtTime(0, t);
          shutter.linearRampToValueAtTime(peak, t + .003);
          shutter.linearRampToValueAtTime(0, t + .039);
        }
      }
      for (const {level, score, amplitude} of voices) {
        level.setTargetAtTime(score[next] * amplitude, now, 1.25);
      }
      stage = next;
    }
  };
})();
