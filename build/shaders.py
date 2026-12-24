"""从 TouchDesigner 版的 GLSL 生成 ../shaders 里的 sim / shade / comp / finish 四个 WGSL。

    python build/shaders.py

另外两个（volume.wgsl、draw.wgsl）是手写的。TD 专用的输入输出在这里换掉，算法部分逐句照搬。
"""
import json
import os
import re
from glsl2wgsl import convert

HERE = os.path.dirname(os.path.abspath(__file__)).replace('\\', '/')
FILM, BASE, OUT = HERE + '/../../christmas', HERE + '/../../shaders', HERE + '/../shaders'


def read(p):
    return open(p, encoding='utf-8').read()


def swap(text, *pairs):
    for a, b in pairs:
        if text.count(a) != 1:
            raise ValueError('原来的 shader 变了，找不到（或找到多处）：%s' % a)
        text = text.replace(a, b)
    return text


def cut(text, a, b):
    """去掉从 a 开始、到 b 之前的一段。"""
    i = text.index(a)
    return text[:i] + text[text.index(b, i):]


def constants():
    """借用 build_film.py 生成常量的函数，点云的位置换成网页版的。"""
    src = read(FILM + '/build_film.py')
    ns = dict(json=json, read=lambda p: read(FILM + '/' + p))
    exec(src[src.index('def constants():'):src.index('def swap(')], ns)
    out = [l for l in ns['constants']().split('\n') if 'const uvec2 CL_' not in l]
    clouds = json.loads(read(HERE + '/../assets/clouds.json'))
    return '\n'.join(out + ['const uvec2 CL_%s = uvec2(%du, %du);' % (k.upper(), c['offset'], c['count']) for k, c in clouds.items()])


def write(name, source, text, uniforms=()):
    head = '// 由 build/shaders.py 从 %s 生成，不要直接修改\n' % source
    if uniforms:
        head += '// uniforms: %s\nstruct Uniforms { %s }\n' % (' '.join(n for n, _ in uniforms), ', '.join(n + ': vec4<f32>' for n, _ in uniforms))
    open('%s/%s.wgsl' % (OUT, name), 'w', encoding='utf-8', newline='\n').write(head + text + '\n')
    print('%-7s %5.1f KB  uniform %d' % (name, len(text) / 1e3, len(uniforms)))


def sim():
    common = swap(read(FILM + '/shaders/film_common.glsl'), ('(sqrt(b.y) * r)', '(sqrt(b.y) * r * 1.2)'))      # 网页版的点云稀一些，散开得远一点
    common = cut(common, 'Texel cloudAt(uvec2 cloud, uint k) {', 'Target blank()') .replace('// 从图集里取一个点', 'Texel cloudAt(uvec2 cloud, uint k);')
    scenes = swap(read(FILM + '/shaders/film_scenes.glsl'),
                  ('x.p.y > -0.32', 'x.p.y > -0.40'),                   # 自己写祝福时，y 的尾巴也要去掉
                  ('p = x.p; n = x.n; ex = x.ex;', 'p = x.p; n = x.n; ex = x.ex;\n        if (SNOW.z > 0.5 && p.y > -0.40)                        // 竖屏：Merry 和 Christmas 分成两行\n            p.xy += p.x < -0.275 ? vec2(0.98, 0.80) : vec2(-0.90, 0.0);'),
                  ('0.30 * sin(2.0 * s + TAU * a.y)', '0.30 * (sin(2.0 * s + TAU * a.y) - sin(TAU * a.y))'))       # 从原位散开，不要一开始就跳到旁边
    main = swap(read(FILM + '/shaders/film_sim.glsl'),
                ('void main() {\n    const uint id = TDIndex();\n    if (id >= TDNumElements())\n        return;\n', 'void simulate(uint id) {\n'),
                ('id < TDInputNumPoints(1) && TDIn_Frame(1, id) != 0u', '!fresh'), ('have ? TDIn_Frame(1, id) : 0u', '0u'))
    main = cut(main, 'if (have && last == uFrame) {', 'const vec3 h = rnd(id, 1u);')
    main = re.sub(r'Frame\[id\] = uFrame;', '', main)
    main = re.sub(r'\b(PrevP|P|Vel|Life|Weight|Col|Nrm|Siz)\[id\]', r'o_\1', re.sub(r'TDIn_(\w+)\(1, id\)', r'i_\1', main))
    fields = dict(P='vec3', PrevP='vec3', Vel='vec3', Life='float', Weight='float', Col='vec4', Nrm='vec4', Siz='float')
    ext = {k + n: (t, k + n) for k in ('i_', 'o_') for n, t in fields.items()}
    ext.update(uF=(('vec4', 32), 'uF'), fresh=('bool', 'fresh'), uFrame=('uint', '1u'), uPhase=('float', 'S.phase'), sStars=('sampler2D', 'sStars'), sWish=('sampler2D', 'sWish'))
    text, _ = convert('\n'.join((read(BASE + '/common.glsl'), read(BASE + '/flow.glsl'), constants(), common, scenes, main)), ext)
    write('sim', 'christmas/shaders/film_*.glsl', read(HERE + '/sim_io.wgsl') + text)


def shade():
    text = film_text('particle_vert', 'particle.vert')
    v = text.index('out Vertex {')
    text = text[:v] + 'vec4 o_color, o_shape, o_edge, o_quant, o_core, o_depth, o_pos;\nfloat o_size;\n' + text[text.index('} oVert;') + 8:]
    text = re.sub(r'oVert\.(\w+)', r'o_\1', text).replace('gl_Position', 'o_pos').replace('gl_PointSize', 'o_size').replace('gl_VertexID', 'vid')
    text = text.replace('TDPos()', 'i_P').replace('void main()', 'void sprite()')
    text = re.sub(r'TDAttrib_(\w+)\(\)', r'i_\1', text)
    text = re.sub(r'uniform sampler3D s(Ao|Dens);[^\n]*\n|uniform vec4 u(Light3|Color3|Blend);[^\n]*\n', '', text)
    text = swap(text, ('textureLod(sAo, uvw, 0.0).r', 't.w'), ('\n             + shade(p, v, n, surf, uLight2, uColor2, t.z) + shade(p, v, n, surf, uLight3, uColor3, t.w)', '\n             + shade(p, v, n, surf, uLight2, uColor2, t.z)'),
                ('size = ceil((size + 2.0 * over) * 8.0) / 8.0;', ''), ('o_pos = vec4(at, 0.5, 1.0);', 'o_pos = vec4(mid, 0.5, 1.0);'),
                ('vec3 gAlb;', 'vec3 gAlb;\nuniform vec4 uCamRight, uCamUp;\nvec4 TDWorldToProj(vec3 p) { const vec3 q = p - uCamPos.xyz; return vec4(dot(q, uCamRight.xyz) / uCamRight.w, dot(q, uCamUp.xyz) / uCamUp.w, 0.0, dot(q, uCamFwd.xyz)); }'))
    ext = dict(vid=('int', 'vid'), i_P=('vec3', 'i_P'), i_PrevP=('vec3', 'i_PrevP'), i_Weight=('float', 'i_Weight'), i_Siz=('float', 'i_Siz'), i_Col=('vec4', 'i_Col'), i_Nrm=('vec4', 'i_Nrm'))
    common = read(BASE + '/common.glsl')
    text, e = convert(common + read(BASE + '/volume_common.glsl') + text, ext)
    write('shade', 'shaders/particle.vert', read(HERE + '/shade_io.wgsl') + text, e.uniforms)


def film_text(name, path):
    """build_film.py 对渲染器 shader 做的修改在它的 shader_text() 里，直接借用。"""
    src = read(FILM + '/build_film.py')
    ns = dict(read=lambda p: read(FILM + '/' + p), original=lambda n: read(BASE + '/' + path), ROOT=FILM, json=json, constants=constants)
    exec(src[src.index('def swap('):src.index('original = ns[')] + src[src.index('def shader_text(name):'):src.index("ns['shader_text'] = shader_text")], ns)
    return ns['shader_text'](name)


def pixels(text):
    text = re.sub(r'const ivec2 px = [^\n]*\n', '', text)
    text = re.sub(r'out vec4 fragColor;', 'vec4 fragColor;', text)
    return text.replace('vUV.st', 'uv').replace('uTDOutputInfo.res', 'res').replace('TDOutputSwizzle', '').replace('void main()', 'void pixel()')


PX = dict(px=('ivec2', 'px'), uv=('vec2', 'uv'), res=('vec4', 'res'))


def comp():
    text = pixels(read(BASE + '/cover.glsl') + read(FILM + '/shaders/film_comp.frag')).replace('sTD2DInputs[0]', 'sPart').replace('sTD2DInputs[1]', 'sMoon')
    text = swap(text, ('/ 1.04 * 0.5 + 0.5).r, 2.3)', '/ 1.04 * vec2(0.5, -0.5) + 0.5).r * 1.14, 2.3)'), ('vec2 grCover(sampler2D s, ivec2 p)', 'vec2 grCover(ivec2 p)'), ('grCover(sPart, px)', 'grCover(px)'))
    i = text.index('vec2 grCover'); j = text.index('uniform vec4 uTop')
    text = text[:i] + re.sub(r'\bs, ', 'sPart, ', text[i:j]) + text[j:]
    text, e = convert(read(BASE + '/common.glsl') + 'uniform vec4 uSize;\n' + text, dict(PX, sPart=('sampler2D', 'sPart'), sMoon=('sampler2D', 'sMoon')))
    write('comp', 'christmas/shaders/film_comp.frag', read(HERE + '/pixel_io.wgsl').replace('/*textures*/', '@group(0) @binding(2) var sPart: texture_2d<f32>;\n@group(0) @binding(3) var sMoon: texture_2d<f32>;') + text, e.uniforms)


def finish():
    text = pixels(film_text('finish_frag', 'finish.frag')).replace('sTD2DInputs[0]', 'sHdr').replace('sTD2DInputs[1]', 'sBloom')
    text = swap(text, ('texture(sBloom, uv)', 'texture(sBloom, vec2(uv.x, 1.0 - uv.y))'), ('uniform vec4 uDebug;', 'uniform vec4 uCursor;\nuniform vec4 uDebug;'))
    # 光标的微光来自 screen.frag，加在编码之后、抖动之前
    text = swap(text, ('    if (uOut.z > 0.5)\n', '''    if (uCursor.z > 0.001) {
        const vec2 d = (uv - uCursor.xy) * vec2(720.0 * res.z / res.w, 720.0);
        const float r = length(d), s = 1.0 + 1.6 * uCursor.w;
        const float light = 0.95 * exp(-r * r / (9.0 * s)) + 0.20 * exp(-r / (11.0 * s)) + 0.055 * exp(-r / (42.0 * s));
        col = 1.0 - (1.0 - col) * (1.0 - clamp(vec3(1.0, 0.74, 0.40) * light * uCursor.z, 0.0, 1.0));
    }
    if (uOut.z > 0.5)
'''))
    text, e = convert(read(BASE + '/common.glsl') + 'uniform vec4 uSize;\n' + text, dict(PX, sHdr=('sampler2D', 'sHdr'), sBloom=('sampler2D', 'sBloom')))
    t = read(HERE + '/pixel_io.wgsl').replace('/*textures*/', '@group(0) @binding(2) var sHdr: texture_2d<f32>;\n@group(0) @binding(3) var sBloom: texture_2d<f32>;')
    write('finish', 'shaders/finish.frag', t + text, e.uniforms)


if __name__ == '__main__':
    sim(); shade(); comp(); finish()
