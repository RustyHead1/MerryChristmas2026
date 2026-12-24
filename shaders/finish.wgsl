// 由 build/shaders.py 从 shaders/finish.frag 生成，不要直接修改
// uniforms: uSize uTone uOut uCursor uDebug uFade
struct Uniforms { uSize: vec4<f32>, uTone: vec4<f32>, uOut: vec4<f32>, uCursor: vec4<f32>, uDebug: vec4<f32>, uFade: vec4<f32> }
@group(0) @binding(0) var<uniform> U: Uniforms;
@group(0) @binding(1) var samp: sampler;
@group(0) @binding(2) var sHdr: texture_2d<f32>;
@group(0) @binding(3) var sBloom: texture_2d<f32>;
var<private> px: vec2<i32>;
var<private> uv: vec2<f32>;          // 原点在左下角，和 TouchDesigner 一致
var<private> res: vec4<f32>;         // 1 / 宽, 1 / 高, 宽, 高

@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4<f32> { return vec4(f32(i & 1u) * 4.0 - 1.0, f32(i >> 1u) * 4.0 - 1.0, 0.0, 1.0); }
@fragment fn fs(@builtin(position) at: vec4<f32>) -> @location(0) vec4<f32> {
  let size = U.uSize.xy;
  px = vec2<i32>(at.xy); res = vec4(1.0 / size, size); uv = vec2(at.x / size.x, 1.0 - at.y / size.y);
  pixel();
  return fragColor;
}

fn sstep1(a: f32, b: f32, x: f32) -> f32 { let t = clamp((x - a) / (b - a), f32(0.0), f32(1.0)); return t * t * (3.0 - 2.0 * t); }
fn nonfinite3(x: vec3<f32>) -> vec3<bool> { return (bitcast<vec3<u32>>(x) & vec3<u32>(0x7f800000u)) == vec3<u32>(0x7f800000u); }
const GR_PI: f32 = 3.14159265358979;
fn grHash3(v_in: vec3<u32>) -> vec3<u32> {
  var v = v_in;
  v = ((v * 1664525u) + 1013904223u);
  v.x += (v.y * v.z);
  v.y += (v.z * v.x);
  v.z += (v.x * v.y);
  v ^= (v >> vec3<u32>(16u));
  v.x += (v.y * v.z);
  v.y += (v.z * v.x);
  v.z += (v.x * v.y);
  return v;
}
fn grRand3(v: vec3<u32>) -> vec3<f32> {
  return (vec3<f32>((grHash3(v) >> vec3<u32>(8u))) * (1.0 / 16777216.0));
}
fn grBad(v: vec3<f32>) -> bool {
  return (any(nonfinite3(v)) || any(nonfinite3(v)));
}
var<private> fragColor: vec4<f32>;
fn agx(c_in: vec3<f32>) -> vec3<f32> {
  var c = c_in;
  c = (mat3x3<f32>(0.842479062253094, 0.0423282422610123, 0.0423756549057051, 0.0784335999999992, 0.878468636469772, 0.0784336, 0.0792237451477643, 0.0791661274605434, 0.879142973793104) * c);
  var x: vec3<f32> = clamp(((log2(max(c, vec3<f32>(1e-10))) + 12.47393) / (12.47393 + 4.026069)), vec3<f32>(0.0), vec3<f32>(1.0));
  let x2: vec3<f32> = (x * x);
  let x4: vec3<f32> = (x2 * x2);
  x = ((((((((15.5 * x4) * x2) - ((40.14 * x4) * x)) + (31.96 * x4)) - ((6.868 * x2) * x)) + (0.4298 * x2)) + (0.1191 * x)) - 0.00232);
  x = (mat3x3<f32>(1.19687900512017, (-0.0528968517574562), (-0.0529716355144438), (-0.0980208811401368), 1.15190312990417, (-0.0980434501171241), (-0.0990297440797205), (-0.0989611768448433), 1.15107367264116) * x);
  return pow(clamp(x, vec3<f32>(0.0), vec3<f32>(1.0)), vec3<f32>(2.2));
}
fn aces(c_in: vec3<f32>) -> vec3<f32> {
  var c = c_in;
  c *= 0.6;
  return clamp(((c * ((2.51 * c) + 0.03)) / ((c * ((2.43 * c) + 0.59)) + 0.14)), vec3<f32>(0.0), vec3<f32>(1.0));
}
fn encode(c: vec3<f32>) -> vec3<f32> {
  return select((12.92 * c), ((1.055 * pow(max(c, vec3<f32>(1e-6)), vec3<f32>((1.0 / 2.4)))) - 0.055), (c > vec3<f32>(0.0031308)));
}
fn decode(c: vec3<f32>) -> vec3<f32> {
  return select((c / 12.92), pow(((c + 0.055) / 1.055), vec3<f32>(2.4)), (c > vec3<f32>(0.04045)));
}
fn pixel() {
  var col: vec3<f32> = max(textureLoad(sHdr, px, 0).rgb, vec3<f32>(0.0));
  if ((U.uDebug.x < 0.5)) {
    col = ((col + (textureSampleLevel(sBloom, samp, vec2<f32>(uv.x, (1.0 - uv.y)), 0.0).rgb * U.uDebug.y)) * U.uTone.x);
    let e: vec2<f32> = ((uv - 0.5) * vec2<f32>(1.0, 0.72));
    col *= (U.uFade.x * mix(1.0, sstep1(0.78, 0.18, length(e)), U.uFade.y));
    var q2_: vec3<f32>;
    if ((U.uTone.y < 0.5)) {
      q2_ = agx(col);
    } else {
      var q1_: vec3<f32>;
      if ((U.uTone.y < 1.5)) {
        q1_ = aces(col);
      } else {
        q1_ = clamp(col, vec3<f32>(0.0), vec3<f32>(1.0));
      }
      q2_ = q1_;
    }
    col = q2_;
  }
  col = encode(clamp(col, vec3<f32>(0.0), vec3<f32>(1.0)));
  if ((U.uDebug.x < 0.5)) {
    col = (((col - 0.5) * U.uTone.z) + 0.5);
    col = clamp(mix(vec3<f32>(dot(col, vec3<f32>(0.2126, 0.7152, 0.0722))), col, vec3<f32>(U.uTone.w)), vec3<f32>(0.0), vec3<f32>(1.0));
    if ((U.uOut.x > 0.0)) {
      let r: vec3<f32> = grRand3(vec3<u32>(vec2<u32>(px), u32(U.uOut.w)));
      let lum: f32 = dot(col, vec3<f32>(0.2126, 0.7152, 0.0722));
      col += (((((r.x + r.y) - 1.0) * U.uOut.x) * 0.1) * sqrt(max((lum * (1.0 - lum)), 0.0)));
    }
  }
  if ((U.uCursor.z > 0.001)) {
    let d: vec2<f32> = ((uv - U.uCursor.xy) * vec2<f32>(((720.0 * res.z) / res.w), 720.0));
    let r: f32 = length(d);
    let s: f32 = (1.0 + (1.6 * U.uCursor.w));
    let light: f32 = (((0.95 * exp((((-r) * r) / (9.0 * s)))) + (0.20 * exp(((-r) / (11.0 * s))))) + (0.055 * exp(((-r) / (42.0 * s)))));
    col = (1.0 - ((1.0 - col) * (1.0 - clamp(((vec3<f32>(1.0, 0.74, 0.40) * light) * U.uCursor.z), vec3<f32>(0.0), vec3<f32>(1.0)))));
  }
  if ((U.uOut.z > 0.5)) {
    col = decode(clamp(col, vec3<f32>(0.0), vec3<f32>(1.0)));
  } else if ((U.uOut.y > 0.0)) {
    let a: vec3<f32> = grRand3(vec3<u32>(vec2<u32>(px), 11u));
    let b: vec3<f32> = grRand3(vec3<u32>(vec2<u32>(px), 29u));
    col += (((a + b) - 1.0) * U.uOut.y);
  }
  fragColor = vec4<f32>(clamp(col, vec3<f32>(0.0), vec3<f32>(1.0)), 1.0);
}
