// Soundtrack and chimes. The audio clock drives the picture, so the two cannot drift apart.
const LENGTH = 300, AFTER_PULSE = 19200 / 48000;

export class Sound {
  constructor() { this.buffers = {}; this.playing = false; this.volume = .9; this.muted = false; this.voices = []; this.offset = 0; this.started = 0; this.latency = 0; }

  /** Decoding works before the first click; hearing it does not, see begin(). */
  open() {
    if (this.ctx) return;
    if (navigator.audioSession) navigator.audioSession.type = 'playback';          // iPhone: play although the ring switch is on silent
    const ctx = this.ctx = new AudioContext({ sampleRate: 48000, latencyHint: 'interactive' });
    this.master = ctx.createGain(); this.master.gain.value = 0;
    const down = ctx.createGain(), shape = ctx.createWaveShaper(), N = 4096, curve = new Float32Array(N + 1);
    for (let i = 0; i <= N; i++) { const x = (i / N * 2 - 1) * 2, a = Math.abs(x); curve[i] = Math.sign(x) * (a < .88 ? a : .88 + .12 * Math.tanh((a - .88) / .12)); }      // straight up to 0.88, rounded above
    down.gain.value = .5; shape.curve = curve;
    this.master.connect(down).connect(shape).connect(ctx.destination);
  }

  async load(name, bytes) {
    this.open(); const copy = bytes.slice(0);
    this.buffers[name] = await this.ctx.decodeAudioData(bytes).catch(e => { if (typeof AudioDecoder === 'undefined') throw e; return decodeOpus(this.ctx, copy); });
    if (name === 'noel') this.findStart();
  }

  /** Decoders disagree about the first sample, so the file carries a pulse in the silence before the music. */
  findStart() {
    const b = this.buffers.noel, a = b.getChannelData(0), end = Math.floor(.24 * b.sampleRate); let k = 0;
    for (let i = 0; i < end; i++) if (a[i] > a[k]) k = i;
    if (a[k] < .1) throw new Error('soundtrack: no sync pulse');
    this.loopStart = k / b.sampleRate + AFTER_PULSE;
  }

  get ready() { return !!this.buffers.noel; }

  async begin() {
    this.open(); await this.ctx.resume(); this.level(.01);
  }

  level(tau = .03) { if (this.ctx) this.master.gain.setTargetAtTime(this.muted ? 0 : this.volume, this.ctx.currentTime, tau); }

  /** Starts the soundtrack at film time T, with a short crossfade when it is already running. */
  play(T) {
    this.stop();
    if (!this.ready || this.ctx.state !== 'running') return false;
    const { ctx } = this, src = ctx.createBufferSource(), gain = ctx.createGain(), at = ctx.currentTime + .02;
    src.buffer = this.buffers.noel; src.loop = true; src.loopStart = this.loopStart; src.loopEnd = this.loopStart + LENGTH;
    gain.gain.setValueAtTime(0, at); gain.gain.linearRampToValueAtTime(1, at + .02);
    src.connect(gain).connect(this.master); src.start(at, this.loopStart + T);
    Object.assign(this, { src, gain, offset: T, started: at, playing: true });
    return true;
  }

  stop() {
    if (!this.src) return;
    const t = this.ctx.currentTime;
    this.gain.gain.cancelScheduledValues(t); this.gain.gain.setTargetAtTime(0, t, .012); this.src.stop(t + .1);
    this.src = null; this.playing = false;
  }

  /** Film time that is leaving the loudspeaker now, or null. */
  time() {
    if (!this.playing || this.ctx.state !== 'running') return null;
    const l = this.ctx.outputLatency || this.ctx.baseLatency || 0;
    this.latency += (Math.min(l, .5) - this.latency) * (this.latency ? .02 : 1);
    return (this.offset + this.ctx.currentTime - this.started - this.latency + LENGTH) % LENGTH;
  }

  sample(name, speed, pan, gain) {
    const { ctx } = this, buffer = this.buffers[name];
    if (!buffer || ctx.state !== 'running' || this.muted) return;
    const src = ctx.createBufferSource(), g = ctx.createGain(), p = ctx.createStereoPanner();
    src.buffer = buffer; src.playbackRate.value = speed; g.gain.value = gain * 1.3; p.pan.value = Math.min(Math.max(pan, -1), 1);
    src.connect(g).connect(p).connect(this.master); src.start();
    this.voices.push(src); src.onended = () => { this.voices = this.voices.filter(v => v !== src); };
    if (this.voices.length > 14) this.voices.shift().stop();
  }

  /** Breath on the microphone. Nothing is recorded or sent; only its loudness is read. ended() is called when the system takes the microphone away. */
  async microphone(on, ended) {
    // iPhone: a session of the type 'playback' is not allowed to record, so it changes for as long as the microphone is on
    const session = type => { if (navigator.audioSession) navigator.audioSession.type = type; };
    if (!on) { this.mic?.getTracks().forEach(t => t.stop()); this.input?.disconnect(); this.mic = this.input = this.meter = null; session('playback'); return; }
    this.open(); session('play-and-record');
    // Phones cancel the echo with the processing for calls, which takes a breath for noise and removes it. So they give the plain sound, see Breath
    const { ctx } = this, plain = matchMedia('(pointer: coarse)').matches;
    try {
      this.mic = await navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: !plain, noiseSuppression: false, autoGainControl: false } });
      this.mic.getAudioTracks()[0].onended = () => { this.microphone(false); ended?.(); };
      const meter = ctx.createAnalyser(); meter.fftSize = 2048; this.samples = new Float32Array(2048);
      let end = this.input = ctx.createMediaStreamSource(this.mic);                    // kept in a field, or the browser may clear it away
      if (plain) for (const [type, frequency] of Breath.BAND) { const f = ctx.createBiquadFilter(); f.type = type; f.frequency.value = frequency; end = end.connect(f); }
      end.connect(meter); this.detector = plain ? new Breath() : null; this.meter = meter;
    } catch (e) { await this.microphone(false); throw e; }
    if (ctx.state !== 'running') ctx.resume().catch(console.error);                   // the change of type can interrupt the sound
  }

  /** Strength of the breath, 0 to 1.5. */
  breath() {
    if (!this.meter) return 0;
    this.meter.getFloatTimeDomainData(this.samples); let s = 0; for (const x of this.samples) s += x * x;
    const level = Math.sqrt(s / this.samples.length);
    return this.detector ? this.detector.step(level, performance.now() / 1000) : Math.min(Math.max(level * 12 - .15, 0), 1.5);
  }
}

/** Finds a breath in the plain sound of a phone's microphone, which also hears the film. A breath is strongest in the deep
 *  tones, where the small loudspeaker of a phone is almost silent. Microphones differ in loudness, so what counts is how far
 *  the level rises above the usual one. */
export class Breath {
  static BAND = [['highpass', 30], ['lowpass', 130], ['lowpass', 130]];
  constructor() { this.usual = 0; this.age = 0; this.last = null; }
  step(level, now) {
    const dt = Math.min(now - (this.last ?? now), .1); this.last = now;
    if (level < 1e-7) return 0;                                         // the microphone has not started yet
    this.age += dt;
    const over = 20 * Math.log10(level / Math.max(this.usual, 5e-4)), tau = this.age < .6 ? .1 : level < this.usual ? .6 : over > 10 ? 20 : 3;
    this.usual += (level - this.usual) * (1 - Math.exp(-dt / tau));
    return this.age < .6 ? 0 : Math.min(Math.max((over - 10) / 14, 0), 1.5);                // begins at 10 dB, full strength at 31 dB
  }
}

/** For browsers whose decodeAudioData does not know Ogg files: takes the Opus packets out and decodes them with WebCodecs. */
export async function decodeOpus(ctx, bytes) {
  const d = new Uint8Array(bytes), v = new DataView(bytes), packets = []; let part = [], end = 0;
  for (let o = 0; o + 27 <= d.length && v.getUint32(o) === 0x4f676753;) {                // "OggS"
    const n = d[o + 26]; let at = o + 27 + n; end = Number(v.getBigInt64(o + 6, true));
    for (let i = 0; i < n; i++) {
      const l = d[o + 27 + i]; part.push(d.subarray(at, at + l)); at += l;
      if (l < 255) { const p = new Uint8Array(part.reduce((s, x) => s + x.length, 0)); let k = 0; for (const x of part) { p.set(x, k); k += x.length; } packets.push(p); part = []; }
    }
    o = at;
  }
  const head = packets[0], skip = head[10] | head[11] << 8, channels = head[9], out = ctx.createBuffer(channels, end - skip, 48000); let at = -skip, failed = null;
  const decoder = new AudioDecoder({
    error: e => { failed = e; },
    output: a => {
      const n = a.numberOfFrames, x = new Float32Array(n), from = Math.max(-at, 0), count = Math.min(n - from, out.length - Math.max(at, 0));
      for (let c = 0; c < channels && count > 0; c++) { a.copyTo(x, { planeIndex: c, format: 'f32-planar' }); out.copyToChannel(x.subarray(from, from + count), c, at + from); }
      at += n; a.close();
    } });
  decoder.configure({ codec: 'opus', sampleRate: 48000, numberOfChannels: channels });
  for (let i = 2; i < packets.length; i++) {
    decoder.decode(new EncodedAudioChunk({ type: 'key', timestamp: (i - 2) * 20000, duration: 20000, data: packets[i] }));
    if (decoder.decodeQueueSize > 400) await new Promise(r => setTimeout(r, 4));
  }
  await decoder.flush(); decoder.close(); if (failed) throw failed;
  return out;
}
