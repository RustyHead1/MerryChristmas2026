struct Sim { count: u32, first: u32, phase: f32, pad: f32 }        // 粒子数；编号不小于 first 的直接放到目标位置；流场相位
@group(0) @binding(0) var<uniform> uF: array<vec4<f32>, 32>;
@group(0) @binding(1) var<uniform> S: Sim;
@group(0) @binding(2) var<storage, read_write> stA: array<vec4<u32>>;   // 位置 xyz；可见度, 截面倍数
@group(0) @binding(3) var<storage, read_write> stB: array<vec4<u32>>;   // 这一帧的位移 xyz, 松开的程度；速度 xyz, 0
@group(0) @binding(4) var<storage, read_write> stC: array<vec4<u32>>;   // 颜色, 发光；法线, 表面程度
@group(0) @binding(5) var<storage, read> atlas: array<vec4<u32>>;
@group(0) @binding(6) var sStars: texture_2d<f32>;
@group(0) @binding(7) var sWish: texture_2d<f32>;

var<private> fresh: bool;
var<private> i_P: vec3<f32>; var<private> i_Vel: vec3<f32>; var<private> i_Life: f32; var<private> i_Weight: f32; var<private> i_Siz: f32;
var<private> i_Col: vec4<f32>; var<private> i_Nrm: vec4<f32>;
var<private> o_P: vec3<f32>; var<private> o_PrevP: vec3<f32>; var<private> o_Vel: vec3<f32>; var<private> o_Life: f32; var<private> o_Weight: f32; var<private> o_Siz: f32;
var<private> o_Col: vec4<f32>; var<private> o_Nrm: vec4<f32>;

// 从点云里取一个点。打包方式见 js/assets.js
fn cloudAt(cloud: vec2<u32>, k: u32) -> Texel {
  let d = atlas[cloud.x + k % cloud.y];
  let q = unpack2x16float(d.w); let zx = unpack2x16snorm(d.y).x; let c = unpack4x8unorm(d.z);
  var o: Texel;
  o.p = vec3(unpack2x16snorm(d.x), zx) * 3.0;
  o.col = c.rgb * c.rgb;
  let e = unpack4x8unorm(d.y).zw * 2.0 - 1.0;
  var n = vec3(e, 1.0 - abs(e.x) - abs(e.y));
  if (n.z < 0.0) { let t = (1.0 - abs(n.yx)) * select(vec2(-1.0), vec2(1.0), n.xy >= vec2(0.0)); n.x = t.x; n.y = t.y; }
  o.n = normalize(n);
  o.em = q.x;
  o.ex = q.y;
  return o;
}

@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) g: vec3<u32>, @builtin(num_workgroups) w: vec3<u32>) {
  let id = g.x + g.y * w.x * 64u;
  if (id >= S.count) { return; }
  let a = stA[id]; let b = stB[id]; let c = stC[id];
  fresh = id >= S.first;
  i_P = bitcast<vec3<f32>>(a.xyz);
  let ws = unpack2x16float(a.w); i_Weight = ws.x; i_Siz = ws.y;
  i_Life = unpack2x16float(b.y).y;
  i_Vel = vec3(unpack2x16float(b.z), unpack2x16float(b.w).x);
  i_Col = vec4(unpack2x16float(c.x), unpack2x16float(c.y)); i_Nrm = vec4(unpack2x16float(c.z), unpack2x16float(c.w));
  simulate(id);
  let d = o_P - o_PrevP;
  stA[id] = vec4(bitcast<vec3<u32>>(o_P), pack2x16float(vec2(o_Weight, o_Siz)));
  stB[id] = vec4(pack2x16float(d.xy), pack2x16float(vec2(d.z, o_Life)), pack2x16float(o_Vel.xy), pack2x16float(vec2(o_Vel.z, 0.0)));
  stC[id] = vec4(pack2x16float(o_Col.rg), pack2x16float(o_Col.ba), pack2x16float(o_Nrm.xy), pack2x16float(o_Nrm.zw));
}

