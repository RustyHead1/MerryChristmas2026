// 光晕：13 点降采样（Jimenez, 2014）和 3x3 帐篷核升采样。全程线性，不截断。
@group(0) @binding(0) var<uniform> B: vec4<f32>;            // 阈值, 曝光倍数, 半径, 0
@group(0) @binding(1) var samp: sampler;
@group(0) @binding(2) var a: texture_2d<f32>;
@group(0) @binding(3) var b: texture_2d<f32>;
struct Out { @builtin(position) pos: vec4<f32>, @location(0) uv: vec2<f32> }
@vertex fn vs(@builtin(vertex_index) i: u32) -> Out {
  let p = vec2(f32(i & 1u) * 4.0 - 1.0, f32(i >> 1u) * 4.0 - 1.0);
  return Out(vec4(p, 0.0, 1.0), vec2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5));
}
fn down(uv: vec2<f32>) -> vec3<f32> {
  let t = 1.0 / vec2<f32>(textureDimensions(a));
  var c = textureSampleLevel(a, samp, uv, 0.0).rgb * 0.125;
  for (var i = 0; i < 4; i++) {
    let s = vec2(f32(i & 1), f32(i >> 1u)) * 2.0 - 1.0; let x = select(vec2(s.x, 0.0), vec2(0.0, s.x), i > 1);
    c += textureSampleLevel(a, samp, uv + t * s, 0.0).rgb * 0.125 + textureSampleLevel(a, samp, uv + t * 2.0 * s, 0.0).rgb * 0.03125 + textureSampleLevel(a, samp, uv + t * 2.0 * x, 0.0).rgb * 0.0625;
  }
  return c;
}
@fragment fn bright(i: Out) -> @location(0) vec4<f32> {
  let c = max(down(i.uv), vec3(0.0)); let l = max(c.r, max(c.g, c.b)) * B.y; let k = max(B.x * 0.5, 1e-4);
  let soft = clamp(l - B.x + k, 0.0, 2.0 * k);
  return vec4(c * (max(soft * soft / (4.0 * k), l - B.x) / max(l, 1e-6)), 1.0);
}
@fragment fn shrink(i: Out) -> @location(0) vec4<f32> { return vec4(down(i.uv), 1.0); }
@fragment fn grow(i: Out) -> @location(0) vec4<f32> {
  let t = 1.0 / vec2<f32>(textureDimensions(b));
  var c = vec3(0.0);
  for (var y = -1; y <= 1; y++) { for (var x = -1; x <= 1; x++) { c += textureSampleLevel(b, samp, i.uv + t * vec2(f32(x), f32(y)), 0.0).rgb * f32((2 - abs(x)) * (2 - abs(y))); } }
  return vec4(mix(textureSampleLevel(a, samp, i.uv, 0.0).rgb, c / 16.0, B.z), 1.0);
}
