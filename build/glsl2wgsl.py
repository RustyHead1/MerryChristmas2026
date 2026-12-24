"""把影片用到的那部分 GLSL 转成 WGSL。只支持这里出现过的写法，遇到不认识的会直接报错。

处理的差异：隐式类型转换、三目运算、给多个分量赋值（p.xz = ...）、out / inout 参数、宏、函数参数不可修改、保留字。
"""
import re

SCALARS = {'float': 'f32', 'int': 'i32', 'uint': 'u32', 'bool': 'bool'}
VEC = {'vec': 'float', 'ivec': 'int', 'uvec': 'uint', 'bvec': 'bool'}
MATS = {'mat2': 2, 'mat3': 3, 'mat4': 4}
SAMPLERS = {'sampler2D': 'ivec2', 'sampler3D': 'ivec3'}
TYPES = {'void', *SCALARS, *MATS, *SAMPLERS, *('%s%d' % (v, n) for v in VEC for n in (2, 3, 4))}
RANK = {'int': 0, 'uint': 1, 'float': 2}
RESERVED = set('''target final from with ref self super mod move on use where match loop of texture sampler alias enable discard array select fn let var ptr struct override const_assert
active handle common filter get set premerge regardless resource shared std type unless using virtual wgsl writeonly readonly mut new null nil pass do end demote module macro
abs acos all any asin atan atan2 ceil clamp cos cross degrees distance dot exp exp2 floor fract length log log2 max min mix modf normalize pow radians reflect round saturate sign sin smoothstep sqrt step tan trunc bitcast'''.split())
TOKEN = re.compile(r'\s+|//[^\n]*|/\*.*?\*/|(0x[0-9a-fA-F]+u?|\d+\.\d*(?:[eE][+-]?\d+)?|\.\d+(?:[eE][+-]?\d+)?|\d+[eE][+-]?\d+|\d+u?|[A-Za-z_]\w*|<<=|>>=|&&|\|\||\+\+|--|<=|>=|==|!=|<<|>>|[-+*/%&|^]=|[-+*/%&|^!~<>=?:;,.(){}\[\]])', re.S)


def tokens(s):
    out, i = [], 0
    while i < len(s):
        m = TOKEN.match(s, i)
        if not m:
            raise SyntaxError('无法识别：' + s[i:i + 60])
        if m[1]:
            out.append(m[1])
        i = m.end()
    return out


def preprocess(src):
    """取出 #define，展开全部宏，返回记号序列。"""
    macros, body = {}, []
    for line in src.split('\n'):
        m = re.match(r'\s*#define\s+(\w+)(\(([^)]*)\))?\s+(.*)', line)
        if m:
            macros[m[1]] = ([a.strip() for a in m[3].split(',')] if m[2] else None, tokens(m[4]))
        elif not re.match(r'\s*#', line):
            body.append(line)

    def expand(ts, ban=frozenset()):
        out, i = [], 0
        while i < len(ts):
            t = ts[i]; i += 1
            if t not in macros or t in ban:
                out.append(t); continue
            params, text = macros[t]
            if params is None:
                out += expand(text, ban | {t}); continue
            assert ts[i] == '('
            depth, args, cur = 1, [], []
            i += 1
            while depth:
                a = ts[i]; i += 1
                depth += (a in '([') - (a in ')]')
                if depth == 0 or (a == ',' and depth == 1):
                    args.append(expand(cur, ban)); cur = []
                else:
                    cur.append(a)
            m = dict(zip(params, args))
            out += expand([y for x in text for y in (m[x] if x in m else [x])], ban | {t})
        return out
    return expand(tokens('\n'.join(body)))


class Parser:
    def __init__(self, ts):
        self.t, self.i, self.types = ts, 0, set(TYPES)

    def peek(self, k=0):
        return self.t[self.i + k] if self.i + k < len(self.t) else ''

    def next(self):
        self.i += 1
        return self.t[self.i - 1]

    def eat(self, x):
        if self.peek() != x:
            raise SyntaxError('应为 %s，实为 %s：%s' % (x, self.peek(), ' '.join(self.t[max(self.i - 12, 0):self.i + 8])))
        self.i += 1

    def maybe(self, x):
        if self.peek() == x:
            self.i += 1
            return True

    def unit(self):
        out = []
        while self.peek():
            q = []
            while self.peek() in ('const', 'uniform', 'precise', 'in', 'out', 'flat'):
                q.append(self.next())
            if self.maybe('struct'):
                name = self.next(); self.types.add(name); self.eat('{'); f = []
                while not self.maybe('}'):
                    t = self.next()
                    while True:
                        f.append((self.next(), t))
                        if not self.maybe(','):
                            break
                    self.eat(';')
                self.eat(';'); out.append(('struct', name, f)); continue
            t = self.next(); name = self.next()
            if self.peek() == '(':
                self.next(); ps = []
                while not self.maybe(')'):
                    mode = 'in'
                    while self.peek() in ('in', 'out', 'inout', 'const'):
                        mode = self.next()
                    if self.peek() == 'void':
                        self.next(); continue
                    pt = self.next(); ps.append((mode, pt, self.next())); self.maybe(',')
                out.append(('func', t, name, ps, None if self.maybe(';') else self.block()))
            else:
                out.append(('global', q, t, self.declarators(name)))
        return out

    def declarators(self, name=None):
        out = []
        while True:
            n = name or self.next(); name = None
            size = None
            if self.maybe('['):
                size = self.expr(); self.eat(']')
            out.append((n, size, self.assign() if self.maybe('=') else None))
            if not self.maybe(','):
                self.eat(';')
                return out

    def block(self):
        self.eat('{'); out = []
        while not self.maybe('}'):
            out.append(self.stmt())
        return ('block', out)

    def stmt(self):
        t = self.peek()
        if t == '{':
            return self.block()
        if self.maybe(';'):
            return ('block', [])
        if self.maybe('if'):
            self.eat('('); c = self.expr(); self.eat(')'); a = self.stmt()
            return ('if', c, a, self.stmt() if self.maybe('else') else None)
        if self.maybe('for'):
            self.eat('('); init = self.stmt(); c = self.expr(); self.eat(';'); s = self.expr(); self.eat(')')
            return ('for', init, c, s, self.stmt())
        if self.maybe('return'):
            e = None if self.peek() == ';' else self.expr()
            self.eat(';'); return ('return', e)
        if t in ('break', 'continue', 'discard'):
            self.next(); self.eat(';'); return (t,)
        const = False
        while self.peek() in ('const', 'precise'):
            const |= self.next() == 'const'
        if const or (self.peek() in self.types and re.match(r'[A-Za-z_]', self.peek(1))):
            return ('decl', const, self.next(), self.declarators())
        e = self.expr(); self.eat(';')
        return ('expr', e)

    def expr(self):
        return self.assign()

    def assign(self):
        a = self.ternary()
        if self.peek() in ('=', '+=', '-=', '*=', '/=', '%=', '&=', '|=', '^=', '<<=', '>>='):
            return ('assign', self.next()[:-1], a, self.assign())
        return a

    def ternary(self):
        c = self.binary(0)
        if self.maybe('?'):
            a = self.assign(); self.eat(':')
            return ('tern', c, a, self.assign())
        return c

    LEVELS = (('||',), ('&&',), ('|',), ('^',), ('&',), ('==', '!='), ('<', '>', '<=', '>='), ('<<', '>>'), ('+', '-'), ('*', '/', '%'))

    def binary(self, k):
        if k == len(self.LEVELS):
            return self.unary()
        a = self.binary(k + 1)
        while self.peek() in self.LEVELS[k]:
            a = ('bin', self.next(), a, self.binary(k + 1))
        return a

    def unary(self):
        if self.peek() in ('-', '!', '~', '+', '++', '--'):
            return ('un', self.next(), self.unary())
        e = self.primary()
        while True:
            if self.maybe('.'):
                e = ('mem', e, self.next())
            elif self.maybe('['):
                e = ('idx', e, self.expr()); self.eat(']')
            elif self.peek() in ('++', '--'):
                e = ('post', self.next(), e)
            else:
                return e

    def primary(self):
        t = self.next()
        if t == '(':
            e = self.expr(); self.eat(')')
            return e
        if re.match(r'[\d.]', t):
            return ('num', t)
        if t in self.types and self.peek() == '[':
            self.eat('['); n = self.expr(); self.eat(']')
            return ('array', t, n, self.args())
        if self.peek() == '(':
            return ('call', t, self.args())
        return ('id', t)

    def args(self):
        self.eat('('); out = []
        while not self.maybe(')'):
            out.append(self.assign()); self.maybe(',')
        return out


class Ex:
    def __init__(self, code, type, lit=None):
        self.code, self.type, self.lit = code, type, lit


def size(t):
    return int(t[-1]) if isinstance(t, str) and t[:-1] in VEC else 1 if t in SCALARS else 0


def scalar(t):
    return VEC[t[:-1]] if size(t) > 1 else t


def vec(s, n):
    return s if n == 1 else next(k for k, v in VEC.items() if v == s) + str(n)


def wgsl(t):
    if isinstance(t, tuple):
        return 'array<%s, %s>' % (wgsl(t[0]), t[1])
    if size(t) > 1:
        return 'vec%d<%s>' % (size(t), SCALARS[scalar(t)])
    return SCALARS.get(t) or ('mat%dx%d<f32>' % (MATS[t], MATS[t]) if t in MATS else t)


HELPERS = '''
fn sstep%(n)s(a: %(t)s, b: %(t)s, x: %(t)s) -> %(t)s { let t = clamp((x - a) / (b - a), %(t)s(0.0), %(t)s(1.0)); return t * t * (3.0 - 2.0 * t); }
fn gmod%(n)s(x: %(t)s, y: %(t)s) -> %(t)s { return x - y * floor(x / y); }
fn nonfinite%(n)s(x: %(t)s) -> %(b)s { return (bitcast<%(u)s>(x) & %(u)s(0x7f800000u)) == %(u)s(0x7f800000u); }'''


class Emitter:
    """externs：GLSL 里没有定义、由外面的 WGSL 提供的名字 -> (类型, 代码)。"""

    def __init__(self, unit, externs=None, uniform='U'):
        self.unit, self.out, self.lines = unit, [], []
        self.structs = {n: dict(f) for k, n, f in (u for u in unit if u[0] == 'struct')}
        self.funcs = {u[2]: u for u in unit if u[0] == 'func'}
        self.scopes = [{k: (t, c, 'extern') for k, (t, c) in (externs or {}).items()}]
        self.uniforms, self.samplers, self.uniform, self.count, self.hoisted = [], [], uniform, 0, []

    # ---- 名字 ----
    def look(self, n):
        for s in reversed(self.scopes):
            if n in s:
                return s[n]
        raise NameError('没有定义：' + n)

    @staticmethod
    def safe(n):
        return n + '_' if n in RESERVED else n

    def temp(self):
        self.count += 1
        return 'q%d_' % self.count

    def put(self, s):
        self.lines.append(s)

    def collect(self, f):
        keep, self.lines = self.lines, []
        r = f()
        got, self.lines = self.lines, keep
        return r, got

    # ---- 类型 ----
    def to(self, e, t):
        if e.type == t:
            return e.code
        n, m = size(e.type), size(t)
        if n == 1 and m >= 1:
            s = scalar(t)
            if e.lit is not None:
                c = {'float': '%d.0', 'uint': '%du', 'int': '%d', 'bool': '%d'}[s] % e.lit
            else:
                c = e.code if e.type == s else '%s(%s)' % (SCALARS[s], e.code)
            return c if m == 1 else '%s(%s)' % (wgsl(t), c)
        if n == m and n > 1:
            return '%s(%s)' % (wgsl(t), e.code)
        raise TypeError('不能从 %s 转成 %s：%s' % (e.type, t, e.code))

    @staticmethod
    def join(*ts):
        """几个操作数共同的标量类型和分量数。"""
        s = max((scalar(t) for t in ts), key=lambda x: RANK.get(x, -1))
        return s, max(size(t) for t in ts)

    # ---- 表达式 ----
    def ex(self, e):
        return getattr(self, 'x_' + e[0])(*e[1:])

    def x_num(self, t):
        if t.startswith('0x') or t.isdigit() or t[:-1].isdigit() and t.endswith('u'):
            u = t.endswith('u')
            return Ex(t, 'uint' if u else 'int', None if u else int(t, 0))
        return Ex(t + '0' if t.endswith('.') else t, 'float')

    def x_id(self, n):
        if n in ('true', 'false'):
            return Ex(n, 'bool')
        t, c, k = self.look(n)
        return Ex('(*%s)' % c if k == 'ptr' else c, t)

    def x_mem(self, a, m):
        a = self.ex(a)
        if a.type in self.structs:
            return Ex('%s.%s' % (a.code, self.safe(m)), self.structs[a.type][m])
        m = m.translate(str.maketrans('stpq', 'xyzw'))
        return Ex('%s.%s' % (a.code, m), vec(scalar(a.type), len(m)))

    def x_idx(self, a, i):
        a, i = self.ex(a), self.ex(i)
        t = a.type[0] if isinstance(a.type, tuple) else vec('float', MATS[a.type]) if a.type in MATS else scalar(a.type)
        return Ex('%s[%s]' % (a.code, i.code), t)

    def x_un(self, op, a):
        a = self.ex(a)
        if a.lit is not None and op == '-':
            return Ex('-%d' % a.lit, 'int', -a.lit)
        return Ex('(%s%s)' % (op, a.code), a.type) if op != '+' else a

    def x_bin(self, op, a, b):
        a, b = self.ex(a), self.ex(b)
        if op in ('&&', '||'):
            return Ex('(%s %s %s)' % (a.code, op, b.code), 'bool')
        if a.type in MATS or b.type in MATS:
            t = a.type if a.type in MATS and (b.type in MATS or size(b.type) == 1) else b.type if a.type in MATS or size(a.type) == 1 else a.type
            return Ex('(%s * %s)' % (a.code if a.type in MATS or size(a.type) > 1 else self.to(a, 'float'), b.code if b.type in MATS or size(b.type) > 1 else self.to(b, 'float')), t)
        if op in ('<<', '>>'):
            return Ex('(%s %s %s)' % (a.code, op, self.to(b, vec('uint', size(a.type)))), a.type)
        s, n = self.join(a.type, b.type)
        if op in ('==', '!=', '<', '>', '<=', '>='):
            c = '(%s %s %s)' % (self.to(a, vec(s, n)), op, self.to(b, vec(s, n)))
            return Ex(c if n == 1 else ('all' if op == '==' else 'any') + c, 'bool')
        keep = op not in '&|^'                          # 这几种运算 WGSL 不能一边是向量一边是标量
        f = lambda x: self.to(x, vec(s, size(x.type) if keep else n))
        return Ex('(%s %s %s)' % (f(a), op, f(b)), vec(s, n))

    def heavy(self, e):
        """分支里有自定义函数时用 if，避免两边都算。"""
        if isinstance(e, (tuple, list)):
            return (len(e) > 1 and e[0] == 'call' and e[1] in self.funcs) or any(self.heavy(x) for x in e)
        return False

    def x_tern(self, c, a, b):
        c = self.ex(c)
        (x, la), (y, lb) = self.collect(lambda: self.ex(a)), self.collect(lambda: self.ex(b))
        t = x.type if x.type == y.type else vec(*self.join(x.type, y.type))
        if not la and not lb and not self.heavy(a) and not self.heavy(b) and size(t):
            return Ex('select(%s, %s, %s)' % (self.to(y, t), self.to(x, t), c.code), t)
        n = self.temp()
        self.put('var %s: %s;' % (n, wgsl(t)))
        self.put('if (%s) {' % c.code); self.lines += la; self.put('%s = %s;' % (n, x.code if x.type == t else self.to(x, t)))
        self.put('} else {'); self.lines += lb; self.put('%s = %s;' % (n, y.code if y.type == t else self.to(y, t))); self.put('}')
        return Ex(n, t)

    def x_array(self, t, n, args):
        a = [self.to(self.ex(x), t) for x in args]
        return Ex('array<%s, %d>(%s)' % (wgsl(t), len(a), ', '.join(a)), (t, len(a)))

    def x_assign(self, op, a, b):
        self.store(op, a, self.ex(b))
        return self.ex(a)

    def store(self, op, a, v):
        if a[0] == 'mem':
            base = self.ex(a[1])
            if base.type not in self.structs and len(a[2]) > 1:
                m, t = a[2].translate(str.maketrans('stpq', 'xyzw')), vec(scalar(base.type), len(a[2]))
                n, c = self.temp(), self.to(v, t) if not op or size(v.type) != 1 else self.to(v, scalar(t))
                self.put('let %s = %s;' % (n, '%s.%s %s %s' % (base.code, m, op, c) if op else c))
                for x, y in zip(m, 'xyzw'):
                    self.put('%s.%s = %s.%s;' % (base.code, x, n, y))
                return
        l = self.ex(a)
        if op in ('<<', '>>'):
            c = self.to(v, 'uint')
        elif l.type == v.type or v.type in MATS or l.type in self.structs:
            c = v.code
        else:
            c = self.to(v, scalar(l.type) if op and size(v.type) == 1 else l.type)
        self.put('%s %s= %s;' % (l.code, op, c))

    x_post = x_un

    def x_call(self, name, args):
        if name in self.funcs:
            return self.user(name, args)
        if name in TYPES:
            return self.construct(name, args)
        if name in ('texelFetch', 'textureLod', 'texture', 'textureSize'):
            s = args[0][1]; self.look(s)
            kind = self.look(s)[0]
            if name == 'textureSize':
                return Ex('vec%s<i32>(textureDimensions(%s))' % (SAMPLERS[kind][-1], s), SAMPLERS[kind])
            uv = self.ex(args[1])
            if name == 'texelFetch':
                return Ex('textureLoad(%s, %s, 0)' % (s, uv.code), 'vec4')
            return Ex('textureSampleLevel(%s, samp, %s, 0.0)' % (s, uv.code), 'vec4')
        a = [self.ex(x) for x in args]
        s, n = self.join(*(x.type for x in a)) if name != 'mix' or scalar(a[2].type) != 'bool' else self.join(a[0].type, a[1].type)
        if name in ('min', 'max', 'clamp', 'abs', 'sign') and s != 'float':
            pass
        elif name not in ('any', 'all', 'lessThan', 'lessThanEqual', 'greaterThan', 'greaterThanEqual'):
            s = 'float'
        t = vec(s, n)
        c = [self.to(x, t) if not (name == 'mix' and i == 2 and scalar(x.type) == 'bool') else x.code for i, x in enumerate(a)]
        if name in ('any', 'all'):
            return Ex('%s(%s)' % (name, a[0].code), 'bool')
        op = {'lessThan': '<', 'lessThanEqual': '<=', 'greaterThan': '>', 'greaterThanEqual': '>='}.get(name)
        if op:
            return Ex('(%s %s %s)' % (c[0], op, c[1]), vec('bool', n))
        if name == 'mix' and scalar(a[2].type) == 'bool':
            return Ex('select(%s)' % ', '.join(c), t)
        if name in ('dot', 'length', 'distance'):
            return Ex('%s(%s)' % (name, ', '.join(c)), 'float')
        if name in ('isnan', 'isinf'):
            return Ex('nonfinite%d(%s)' % (n, c[0]), vec('bool', n))
        name = {'smoothstep': 'sstep%d' % n, 'mod': 'gmod%d' % n, 'atan': 'atan2' if len(a) == 2 else 'atan', 'inversesqrt': 'inverseSqrt'}.get(name, name)
        if name not in ('min', 'max', 'clamp', 'abs', 'sign', 'mix', 'step', 'pow', 'floor', 'ceil', 'fract', 'sqrt', 'exp', 'exp2', 'log', 'log2', 'sin', 'cos', 'tan', 'acos', 'asin', 'atan', 'atan2', 'normalize', 'cross', 'reflect', 'round', 'inverseSqrt') and name[:5] not in ('sstep', 'gmod%d' % n):
            raise NameError('没有这个函数：' + name)
        return Ex('%s(%s)' % (name, ', '.join(c)), t)

    def construct(self, name, args):
        a = [self.ex(x) for x in args]
        if name in SCALARS:
            return Ex(a[0].code if a[0].type == name else self.to(a[0], name), name)
        if name in MATS:
            return Ex('%s(%s)' % (wgsl(name), ', '.join(x.code if size(x.type) > 1 else self.to(x, 'float') for x in a)), name)
        s, n = scalar(name), size(name)
        if len(a) == 1:
            if size(a[0].type) > n:
                return Ex('%s(%s.%s)' % (wgsl(name), a[0].code, 'xyzw'[:n]), name)
            return Ex(self.to(a[0], name), name)
        return Ex('%s(%s)' % (wgsl(name), ', '.join(self.to(x, vec(s, size(x.type))) for x in a)), name)

    def user(self, name, args):
        _, ret, _, ps, _ = self.funcs[name]
        code, after = [], []
        for (mode, t, _), a in zip(ps, args):
            if mode == 'in':
                e = self.ex(a); code.append(e.code if e.type == t else self.to(e, t)); continue
            if a[0] == 'id':
                _, c, k = self.look(a[1])
                code.append(c if k == 'ptr' else '&' + c); continue
            n = self.temp()                             # 成员或分量：先复制出来，调用后写回
            self.put('var %s: %s%s;' % (n, wgsl(t), ' = ' + self.ex(a).code if mode == 'inout' else ''))
            code.append('&' + n); after.append((a, Ex(n, t)))
        c = '%s(%s)' % (self.safe(name), ', '.join(code))
        if ret == 'void':
            self.put(c + ';'); r = Ex('', 'void')
        elif after:
            n = self.temp(); self.put('let %s = %s;' % (n, c)); r = Ex(n, ret)
        else:
            r = Ex(c, ret)
        for a, v in after:
            self.store('', a, v)
        return r

    # ---- 语句 ----
    def st(self, s):
        return getattr(self, 's_' + s[0])(*s[1:])

    def s_block(self, ss, brace=True):
        self.scopes.append({})
        if brace:
            self.put('{')
        for s in ss:
            self.st(s)
        if brace:
            self.put('}')
        self.scopes.pop()

    def inner(self, s):
        """if / for 的主体，外层已经写了大括号。"""
        self.s_block(s[1] if s[0] == 'block' else [s], False)

    def s_if(self, c, a, b):
        self.put('if (%s) {' % self.ex(c).code)
        self.inner(a)
        if b:
            _, ls = self.collect(lambda: self.st(b) if b[0] == 'if' else self.inner(b))
            if b[0] == 'if' and ls[0].startswith('if ('):
                self.put('} else ' + ls[0]); self.lines += ls[1:]
                return
            self.put('} else {'); self.lines += ls
        self.put('}')

    def s_for(self, init, c, step, body):
        self.scopes.append({})
        _, a = self.collect(lambda: self.st(init))
        c, x = self.collect(lambda: self.ex(c))
        _, b = self.collect(lambda: self.s_expr(step))
        assert len(a) == 1 and not x and len(b) == 1, 'for 的写法太复杂'
        self.put('for (%s %s; %s) {' % (a[0], c.code, b[0].rstrip(';')))
        self.inner(body)
        self.put('}')
        self.scopes.pop()

    def s_return(self, e):
        if e is None:
            return self.put('return;')
        e = self.ex(e)
        self.put('return %s;' % (e.code if e.type == self.ret else self.to(e, self.ret)))

    def s_break(self): self.put('break;')
    def s_continue(self): self.put('continue;')
    def s_discard(self): self.put('discard;')

    def s_expr(self, e):
        if e[0] == 'assign':
            self.store(e[1], e[2], self.ex(e[3]))
        elif e[0] in ('post', 'un') and e[1] in ('++', '--'):
            self.put('%s%s;' % (self.ex(e[2]).code, e[1]))
        else:
            r = self.ex(e)
            if r.code and e[0] == 'call' and r.type != 'void':
                self.put('_ = %s;' % r.code)

    def s_decl(self, const, t, ds):
        for name, n, init in ds:
            e = self.ex(init) if init else None
            c = self.safe(name)
            if n is not None:
                t2 = (t, self.ex(n).code)
                if const and self.literal(init):         # 全是数字的表提到函数外面
                    h = 'k_%s_%d' % (name, len(self.hoisted)); self.hoisted.append('const %s: %s = %s;' % (h, wgsl(t2), e.code))
                    self.scopes[-1][name] = (t2, h, 'let'); continue
                self.put('var %s = %s;' % (c, e.code) if e else 'var %s: %s;' % (c, wgsl(t2)))
                self.scopes[-1][name] = (t2, c, 'var'); continue
            v = None if e is None else e.code if e.type == t else self.to(e, t)
            self.put('%s %s: %s%s;' % ('let' if const else 'var', c, wgsl(t), ' = ' + v if e else ''))
            self.scopes[-1][name] = (t, c, 'let' if const else 'var')

    def literal(self, e):
        if e[0] == 'array':
            return all(self.literal(x) for x in e[3])
        return e[0] == 'num' or (e[0] == 'un' and self.literal(e[2])) or (e[0] == 'call' and e[1] in TYPES and all(self.literal(x) for x in e[2]))

    def assigned(self, s, n):
        """函数体里有没有改写参数 n。"""
        if not isinstance(s, (tuple, list)):
            return False
        if len(s) > 2 and s[0] in ('assign', 'post', 'un') and (s[0] == 'assign' or s[1] in ('++', '--')):
            l = s[2]
            while l[0] in ('mem', 'idx'):
                l = l[1]
            if l == ('id', n):
                return True
        if len(s) == 3 and s[0] == 'call' and s[1] in self.funcs:
            for (mode, _, _), a in zip(self.funcs[s[1]][3], s[2]):
                while a[0] in ('mem', 'idx'):
                    a = a[1]
                if mode != 'in' and a == ('id', n):
                    return True
        return any(self.assigned(x, n) for x in s)

    def run(self, skip=()):
        for u in self.unit:
            if u[0] == 'struct':
                self.out.append('struct %s { %s }' % (u[1], ', '.join('%s: %s' % (self.safe(n), wgsl(t)) for n, t in u[2])))
            elif u[0] == 'global':
                _, q, t, ds = u
                for n, k, init in ds:
                    if t in SAMPLERS:
                        self.samplers.append((n, t)); self.scopes[0][n] = (t, n, 'extern'); continue
                    if 'uniform' in q:
                        self.uniforms.append((n, t)); self.scopes[0][n] = (t, '%s.%s' % (self.uniform, n), 'extern'); continue
                    t2 = t if k is None else (t, self.ex(k).code)
                    c = self.safe(n)
                    if 'const' in q:
                        e = self.ex(init)
                        self.out.append('const %s: %s = %s;' % (c, wgsl(t2), e.code if e.type == t2 or k is not None else self.to(e, t)))
                    else:
                        self.out.append('var<private> %s: %s;' % (c, wgsl(t2)))
                    self.scopes[0][n] = (t2, c, 'global')
            elif u[4] and u[2] not in skip:
                _, ret, name, ps, body = u
                self.ret, self.lines = ret, []
                self.scopes.append({})
                sig, copy = [], []
                for mode, t, n in ps:
                    c = self.safe(n)
                    if mode != 'in':
                        sig.append('%s: ptr<function, %s>' % (c, wgsl(t))); self.scopes[-1][n] = (t, c, 'ptr'); continue
                    if self.assigned(body, n):
                        sig.append('%s_in: %s' % (c, wgsl(t))); copy.append('var %s = %s_in;' % (c, c)); self.scopes[-1][n] = (t, c, 'var')
                    else:
                        sig.append('%s: %s' % (c, wgsl(t))); self.scopes[-1][n] = (t, c, 'let')
                self.lines += copy
                self.s_block(body[1], False)
                self.scopes.pop()
                depth, ls = 1, []
                for l in self.lines:
                    if l.startswith('}'):
                        depth -= 1
                    ls.append('  ' * depth + l)
                    if l.endswith('{'):
                        depth += 1
                self.out.append('fn %s(%s)%s {\n%s\n}' % (self.safe(name), ', '.join(sig), '' if ret == 'void' else ' -> ' + wgsl(ret), '\n'.join(ls)))
        text = '\n'.join(self.hoisted + self.out)
        help_ = ''
        for n in (1, 2, 3, 4):
            v = dict(n=n, t=wgsl(vec('float', n)), b=wgsl(vec('bool', n)), u=wgsl(vec('uint', n)))
            help_ += '\n'.join(l for l in (HELPERS % v).split('\n') if l and re.match(r'fn (\w+)', l)[1] + '(' in text) + '\n'
        return re.sub(r'\n+', '\n', help_) + text


def convert(src, externs=None, skip=(), uniform='U'):
    e = Emitter(Parser(preprocess(src)).unit(), externs, uniform)
    text = e.run(skip)
    return text, e
