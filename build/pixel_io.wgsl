@group(0) @binding(0) var<uniform> U: Uniforms;
@group(0) @binding(1) var samp: sampler;
/*textures*/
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

