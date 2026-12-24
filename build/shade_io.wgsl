struct Draw { count: u32, pad0: u32, pad1: u32, pad2: u32 }
@group(0) @binding(0) var<uniform> U: Uniforms;
@group(0) @binding(1) var<uniform> D: Draw;
@group(0) @binding(2) var<storage, read> stA: array<vec4<u32>>;
@group(0) @binding(3) var<storage, read> stB: array<vec4<u32>>;
@group(0) @binding(4) var<storage, read> stC: array<vec4<u32>>;
@group(0) @binding(5) var<storage, read_write> sprites: array<vec4<u32>>;     // 每个精灵两个 vec4，读法见 draw.wgsl
@group(0) @binding(6) var<storage, read_write> total: atomic<u32>;
@group(0) @binding(7) var sLight: texture_3d<f32>;
@group(0) @binding(8) var sTau: texture_3d<f32>;
@group(0) @binding(9) var sGlow: texture_3d<f32>;
@group(0) @binding(10) var samp: sampler;

var<private> vid: i32;
var<private> i_P: vec3<f32>; var<private> i_PrevP: vec3<f32>; var<private> i_Weight: f32; var<private> i_Siz: f32;
var<private> i_Col: vec4<f32>; var<private> i_Nrm: vec4<f32>;
var<workgroup> found: atomic<u32>;
var<workgroup> base: u32;

fn exponent(x: f32) -> u32 { return select(0u, u32(clamp(round(log2(x)) + 32.0, 1.0, 63.0)), x > 0.0); }

// 逐粒子算好光照和形状，看得见的紧凑地排进 sprites。先在组内编号，每组只碰一次总计数
@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) g: vec3<u32>, @builtin(num_workgroups) w: vec3<u32>, @builtin(local_invocation_index) li: u32) {
  let id = g.x + g.y * w.x * 64u;
  if (id < D.count) {
    let a = stA[id]; let ws = unpack2x16float(a.w);
    i_Weight = ws.x; i_Siz = ws.y;
    if (i_Weight > 0.002) {
      let b = stB[id]; let c = stC[id];
      vid = i32(id);
      i_P = bitcast<vec3<f32>>(a.xyz);
      i_PrevP = i_P - vec3(unpack2x16float(b.x), unpack2x16float(b.y).x);
      i_Col = vec4(unpack2x16float(c.x), unpack2x16float(c.y)); i_Nrm = vec4(unpack2x16float(c.z), unpack2x16float(c.w));
      sprite();
    }
  }
  let show = o_pos.x < 1.9 && o_pos.w > 0.0 && (o_color.r + o_color.g + o_color.b + o_depth.x) > 0.0;
  var slot = 0u;
  if (show) { slot = atomicAdd(&found, 1u); }
  workgroupBarrier();
  if (li == 0u) { base = atomicAdd(&total, atomicLoad(&found)); }
  let start = workgroupUniformLoad(&base);
  if (!show) { return; }
  let k = 2u * (start + slot);
  let at = (o_pos.xy * vec2(0.5, 0.5) + 0.5) * U.uRes.xy;
  sprites[k] = vec4(bitcast<u32>(at.x), bitcast<u32>(at.y), pack2x16float(min(o_color.rg, vec2(60000.0))), pack2x16float(min(vec2(o_color.b, o_depth.x), vec2(60000.0))));
  let q = select(0u, exponent(o_quant.x) | (exponent(o_quant.y) << 6u) | (exponent(o_quant.z) << 12u) | (exponent(o_depth.y) << 18u) | (exponent(o_depth.w) << 24u), o_quant.x > 0.0);
  sprites[k + 1u] = vec4(pack2x16float(vec2(o_depth.z, o_edge.x)), pack2x16float(vec2(o_shape.z, atan2(o_shape.y, o_shape.x))), pack2x16float(vec2(o_core.x, o_shape.w)), q);
}

