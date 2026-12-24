"""把 TouchDesigner 版（../../christmas）的素材和分镜转成网页用的文件，写进 ../assets。

    python build/export.py            全部
    python build/export.py clouds     只做点云（其余可选：score data moon captions sounds）

点云：每朵云随机抽取一部分点，按空间位置排序后做差分，再用 gzip 压缩。解码见 js/assets.js。
"""
import gzip
import json
import math
import os
import sys
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__)).replace('\\', '/')
SRC, OUT = HERE + '/../../christmas', HERE + '/../assets'
sys.path[:0] = [SRC, SRC + '/python']

# 名字: (保留的点数, 位置的最小刻度, 法线每个分量的位数)
CLOUDS = dict(flake=(350000, .00012, 7), reindeer=(700000, .0003, 7), sleigh=(500000, .0003, 7), carousel=(800000, .0004, 7),
              church=(560000, .0003, 7), village=(1700000, .0004, 6), text=(400000, .0002, 6))


def zigzag(d):
    return np.where(d >= 0, 2 * d, -2 * d - 1).astype(np.uint32)


def planes(a):
    """整数序列 -> 差分 -> 低字节、高字节两个平面。"""
    z = zigzag(np.diff(a.astype(np.int64), prepend=0))
    assert z.max() < 65536
    return [(z & 255).astype(np.uint8), (z >> 8).astype(np.uint8)]


def morton(q):
    k = np.zeros(len(q), np.uint64)
    for b in range(16):
        for a in range(3):
            k |= ((q[:, a].astype(np.uint64) >> np.uint64(b)) & np.uint64(1)) << np.uint64(3 * b + a)
    return k


def palette(rows):
    """值 -> 按出现次数从多到少排的调色板和编号。"""
    u, inv, n = np.unique(rows, axis=0, return_inverse=True, return_counts=True)
    order = np.argsort(-n, kind='stable')
    rank = np.empty(len(u), np.int64); rank[order] = np.arange(len(u))
    return u[order], rank[inv.reshape(-1)]


def lite():
    """手机用的点云：点数是电脑版的四成，下载量和显存随之减少。"""
    clouds(.4, OUT + '/lite')


def clouds(scale=1.0, folder=OUT):
    A = np.load(SRC + '/assets/atlas.npy').reshape(2, -1, 4)
    info = json.load(open(SRC + '/assets/atlas.json'))['clouds']
    rng, out, at = np.random.default_rng(24), {}, 0
    os.makedirs(folder, exist_ok=True)
    for name, (keep, step, bits) in CLOUDS.items():
        o, n = info[name]
        keep = round(keep * scale)
        k = o + rng.choice(n, min(keep, n), replace=False)
        a, b = A[0][k], A[1][k]
        lo = a[:, :3].min(0)
        q = np.round((a[:, :3] - lo) / step).astype(np.int64)
        assert q.max() < 65536
        s = np.argsort(morton(q)); q, a, b = q[s], a[s], b[s]
        c = a[:, 3].astype(np.uint32)
        rgb = np.stack([c & 255, (c >> 8) & 255, (c >> 16) & 255], 1).astype(np.int64)
        if len(np.unique(c)) > 2000:                    # 颜色太多时每通道收到 6 位
            rgb = np.minimum(np.round(rgb / 255 * 63) * 255 / 63, 255).round().astype(np.int64)
        em, ex = b[:, 2].astype(np.float64), b[:, 3].astype(np.float64)
        if len(np.unique(ex)) > 20000:                  # 连续的附加值：收到 1/4096 或 1/256
            f = 4096 if ex.max() < 1 else 256
            ex = np.round(ex * f) / f
        attr, ia = palette(np.stack([rgb[:, 0], rgb[:, 1], rgb[:, 2], em.round(4)], 1))
        exs, ie = palette(ex[:, None])
        m = 2 ** bits - 1
        nrm = np.round((np.clip(b[:, :2], -1, 1) * .5 + .5) * m).astype(np.int64)
        P = [p for i in range(3) for p in planes(q[:, i])] + [p for i in range(2) for p in planes(nrm[:, i])[:1]]
        P += [(ia & 255).astype(np.uint8), (ia >> 8).astype(np.uint8), (ie & 255).astype(np.uint8), (ie >> 8).astype(np.uint8)]
        assert max(len(attr), len(exs)) < 65536
        head = np.concatenate([attr.astype(np.float32).ravel(), exs.astype(np.float32).ravel()]).tobytes()
        raw = head + b''.join(p.tobytes() for p in P)
        z = gzip.compress(raw, 9, mtime=0)
        open('%s/%s.bin' % (folder, name), 'wb').write(z)
        out[name] = dict(offset=at, count=len(q), full=n, lo=[round(float(x), 6) for x in lo], step=step, bits=bits, attrs=len(attr), exs=len(exs), bytes=len(z))
        at += len(q)
        print('%-9s %7d 点  %.2f MB  每点 %.2f 字节   各平面 %s' % (name, len(q), len(z) / 1e6, len(z) / len(q), ' '.join('%.2f' % (len(gzip.compress(p.tobytes(), 6)) / len(q)) for p in P)))
    print('合计 %d 点 %.1f MB' % (at, sum(c['bytes'] for c in out.values()) / 1e6))
    json.dump(out, open(folder + '/clouds.json', 'w'))


def score():
    """每帧的音乐包络（16 个音高段、鼓点、钟声、力度、雪花的生长），加上点击铃声用的音符表。"""
    import film
    import play
    notes = json.load(open(SRC + '/assets/score.json', encoding='utf-8'))['notes']
    s = film.Score(notes)
    u8 = lambda a, top: np.clip(np.round(a / top * 255), 0, 255).astype(np.uint8)
    u16 = lambda a, top: np.clip(np.round(a / top * 65535), 0, 65535).astype('<u2')
    m = [n for n in notes if n[3] in play.MELODIC and n[1] > 0]
    raw = b''.join((np.array([film.STEPS, len(m)], '<u4').tobytes(), np.array([n[0] for n in m], '<f4').tobytes(),
                    *(u16(a, t).tobytes() for a, t in ((s.kick, 1.2), (s.bell, 1.2), (s.energy, 1.2), (s.grow, 1.0))),
                    u8(s.band.T, 1.3).tobytes(), np.array([n[1] for n in m], np.uint8).tobytes(), u8(np.array([n[2] for n in m]), 1.5).tobytes()))
    z = gzip.compress(raw, 9, mtime=0)
    open(OUT + '/score.bin', 'wb').write(z)
    print('乐谱 %d 帧 %d 个音 %.0f KB  力度上限 %.2f' % (film.STEPS, len(m), len(z) / 1e3, max(n[2] for n in m)))


def data():
    """分镜表。K 曲线写成 {"k": [[小节, 值], ...]}。"""
    import shots
    import timeline as tl

    def conv(x):
        if isinstance(x, shots.K):
            return {'k': [[a, conv(b)] for a, b in x]}
        if isinstance(x, dict):
            return {str(k): conv(v) for k, v in x.items()}
        return [conv(v) for v in x] if isinstance(x, (tuple, list)) else x
    out = dict(BAR=tl.BAR, BARS=tl.BARS, STRIDE=tl.STRIDE, CHAPTERS=conv(tl.CHAPTERS), BASE=conv(shots.BASE), SCENES=conv(shots.SCENES), SHOTS=conv(shots.SHOTS), MOVES=conv(shots.MOVES))
    json.dump(out, open(OUT + '/shots.json', 'w', encoding='utf-8'), separators=(',', ':'))
    stars = np.load(SRC + '/assets/stars.npy').astype('<f4')
    open(OUT + '/stars.bin', 'wb').write(gzip.compress(stars.tobytes(), 9, mtime=0))
    print('分镜 %d 个镜头，星星 %s' % (len(shots.SHOTS), stars.shape))


def moon():
    from PIL import Image
    a = np.load(SRC + '/assets/moon.npy')
    print('月面', a.shape, a.min(), a.max())
    Image.fromarray(np.clip(np.round(a[::-1] / 1.14 * 255), 0, 255).astype(np.uint8)).convert('RGB').save(OUT + '/moon.webp', quality=92, method=6)


def captions():
    """片名和章节名：R = 文字，G = 阴影 -> 普通的半透明图片。"""
    from PIL import Image
    a = np.asarray(Image.open(SRC + '/assets/captions.png').convert('RGB')).astype(np.float64) / 255
    j = json.load(open(SRC + '/assets/captions.json'))
    k = a.shape[1] // j['size'][0]
    h = int(j['rects'][9][1] * k)
    r, g = a[:h, :, 0], a[:h, :, 1] * .68
    alpha = 1 - (1 - g) * (1 - r)
    rgb = np.array([1, .975, .93])[None, None] * (r / np.maximum(alpha, 1e-4))[..., None]
    im = np.concatenate([rgb, alpha[..., None]], -1)
    Image.fromarray(np.round(im * 255).astype(np.uint8), 'RGBA').save(OUT + '/captions.webp', quality=88, alpha_quality=95, method=6)
    print('字幕', im.shape, os.path.getsize(OUT + '/captions.webp') // 1000, 'KB', j['rects'][:3])


# 配乐文件的开头：静音里放一个脉冲，播放时靠它找到确切的起点（各浏览器解码后的偏移不一样）；
# 然后是片尾最后 0.25 秒、完整的 300 秒、片头 0.5 秒，首尾相接处编码器两边都有内容，循环时没有接缝。
PULSE, LEAD, TAIL = 4800, 24000, 24000


def sounds():
    """准备给浏览器编码的 PCM，见 build/encode.html。"""
    import wave

    def load(p):
        with wave.open(p) as w:
            return np.frombuffer(w.readframes(w.getnframes()), '<i2').reshape(-1, w.getnchannels()).astype(np.float32) / 32768
    x = load(SRC + '/assets/noel.wav')
    x = x[:, :2] + x[:, 2:]
    print('配乐峰值 %.3f' % np.abs(x).max())
    head = np.zeros((LEAD // 2, 2), np.float32); head[PULSE - 24:PULSE + 25] = .5 * np.hanning(49)[:, None]
    os.makedirs(HERE + '/tmp', exist_ok=True)
    np.concatenate([head, x[-LEAD // 2:], x, x[:TAIL]]).astype('<f4').tofile(HERE + '/tmp/noel.f32')
    for n in ('chime', 'pop'):
        load('%s/assets/%s.wav' % (SRC, n)).astype('<f4').tofile('%s/tmp/%s.f32' % (HERE, n))


if __name__ == '__main__':
    what = sys.argv[1:] or ['clouds', 'lite', 'score', 'data', 'moon', 'captions', 'sounds']
    for w in what:
        globals()[w]()
