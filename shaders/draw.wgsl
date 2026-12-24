// 粒子绘制。精灵由 shade.wgsl 算好；对应 TouchDesigner 版的 particle.frag，外加六角雪晶。
// 能量模型和各项含义见 shade.wgsl（particle.vert）里的说明。
struct Frame { size: vec2<f32>, fill: f32, pad: f32 }
@group(0) @binding(0) var<uniform> F: Frame;
@group(0) @binding(1) var<storage, read> sprites: array<vec4<u32>>;
@group(0) @binding(2) var<storage, read> total: array<u32>;
const BATCH = 16384u;
const PI = 3.14159265;

struct Out {
  @builtin(position) pos: vec4<f32>,
  @location(0) d: vec2<f32>,                                // 离中心多少像素
  @location(1) @interpolate(flat) color: vec4<f32>,         // 颜色, 光学厚度
  @location(2) @interpolate(flat) shape: vec4<f32>,         // 运动方向, 半长, 雪晶
  @location(3) @interpolate(flat) edge: vec4<f32>,          // 半径, 过渡宽度, 亮核的半径, 亮核的过渡宽度
  @location(4) @interpolate(flat) quant: vec4<f32>,         // 取整单位 rgb（0 = 不取整）, 哈希偏移
  @location(5) @interpolate(flat) more: vec4<f32>,          // 看得见的份额, 厚度和份额的取整单位, 亮核的亮度倍数
}

@vertex fn vs(@builtin(vertex_index) v: u32, @builtin(instance_index) batch: u32) -> Out {
  var o: Out;
  o.pos = vec4(2.0, 2.0, 0.0, 1.0);
  let i = batch * BATCH + v / 4u;
  if (i >= total[0]) { return o; }
  let a = sprites[2u * i]; let b = sprites[2u * i + 1u];
  let bd = unpack2x16float(a.w); let zm = unpack2x16float(b.x); let la = unpack2x16float(b.y); let cs = unpack2x16float(b.z);
  let m = zm.y; let w = min(2.0 * m, 2.5); let mc = cs.x; let wc = min(2.0 * mc, 2.0); let L = 2.0 * la.x;
  let dir = vec2(cos(la.y), sin(la.y)); let r = m + 0.5 * w + 0.5;
  let c = vec2(f32(v & 1u), f32((v >> 1u) & 1u)) * 2.0 - 1.0;
  o.d = dir * (c.x * (la.x + r)) + vec2(-dir.y, dir.x) * (c.y * r);
  o.pos = vec4((bitcast<vec2<f32>>(a.xy) + o.d) / F.size * 2.0 - 1.0, 0.0, 1.0);
  o.color = vec4(unpack2x16float(a.z), bd);
  o.shape = vec4(dir, la.x, cs.y);
  o.edge = vec4(m, w, mc, wc);
  let e = (vec4(b.w, b.w >> 6u, b.w >> 12u, b.w >> 18u) & vec4(63u));
  if (b.w != 0u) { o.quant = vec4(exp2(vec3<f32>(e.xyz) - 32.0), f32(((a.x * 2654435769u) ^ (a.y * 1597334677u)) >> 20u)); }
  o.more = vec4(zm.x, exp2(f32(e.w) - 32.0), exp2(f32((b.w >> 24u) & 63u) - 32.0), (2.0 * m * L + PI * (m * m + w * w / 20.0)) / (2.0 * mc * L + PI * (mc * mc + wc * wc / 20.0)));
  return o;
}

@fragment fn fs(i: Out) -> @location(0) vec4<f32> {
  let far = length(vec2(max(abs(dot(i.d, i.shape.xy)) - i.shape.z, 0.0), dot(i.d, vec2(-i.shape.y, i.shape.x))));
  let s = clamp((i.edge.x + 0.5 * i.edge.y - far) / i.edge.y, 0.0, 1.0);
  let odd = ((u32(i.pos.x) + u32(i.pos.y)) & 1u) == 1u;     // alpha 按棋盘格轮流存光学厚度和其中看得见的份额，由 comp.wgsl 还原
  var c = vec4(i.color.rgb, select(i.color.a, i.more.x, odd)) * (s * s * (3.0 - 2.0 * s));
  let t = clamp((i.edge.z + 0.5 * i.edge.w - far) / i.edge.w, 0.0, 1.0);
  c = vec4(c.rgb * F.fill + i.color.rgb * ((1.0 - F.fill) * i.more.w * t * t * (3.0 - 2.0 * t)), c.a);
  let star = fract(i.shape.w);
  if (star > 0.004) {                                       // 近处的落雪画成六角枝晶
    let id = floor(i.shape.w); let a0 = id * 0.41;
    var q = i.d / (i.edge.x + 0.5 * i.edge.y);
    q = vec2(cos(a0) * q.x + sin(a0) * q.y, cos(a0) * q.y - sin(a0) * q.x);
    let g0 = atan2(q.y, q.x) + 0.5235988;
    let a = g0 - 1.0471976 * floor(g0 / 1.0471976) - 0.5235988; let px = 0.75 / i.edge.x;
    q = length(q) * vec2(cos(a), abs(sin(a)));
    var e = max(q.y - 0.045, q.x - 0.97);
    for (var k = 0; k < 3; k++) {
      let f = f32(k); let l = (0.34 - 0.08 * f) * (0.7 + 0.5 * fract(id * 0.61 + 0.3 * f));
      let g = q - vec2(0.28 + 0.21 * f + 0.05 * fract(id * 0.37), 0.0);
      e = min(e, length(g - clamp(dot(g, vec2(0.5, 0.8660254)), 0.0, l) * vec2(0.5, 0.8660254)) - 0.035);
    }
    e = min(e, abs(q.x - 0.20) - 0.03);
    c *= mix(1.0, 2.6 * (1.0 - smoothstep(-px, px, e)) + 0.10, star);
  }
  if (i.quant.x > 0.0) {                                    // 16 位混合会丢掉过小的贡献，先无偏取整
    let u = fract(52.9829189 * fract(dot(i.pos.xy + 5.588238 * i.quant.w, vec2(0.06711056, 0.00583715))));
    let q = vec4(i.quant.rgb, select(i.more.y, i.more.z, odd));
    c = q * floor(c / q + u);
  }
  return c;
}
