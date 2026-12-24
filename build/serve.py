"""本地预览用的服务器：双击，或运行 python build/serve.py [端口]，然后打开 http://localhost:8123

--save 时接受 POST /save/<文件名>，把内容写进 build/tmp。只在重新编码声音和截图检查时使用。
"""
import functools
import http.server
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


class Handler(http.server.SimpleHTTPRequestHandler):
    extensions_map = {**http.server.SimpleHTTPRequestHandler.extensions_map, '.js': 'text/javascript', '.mjs': 'text/javascript', '.wgsl': 'text/plain', '.webp': 'image/webp', '.ogg': 'audio/ogg', '.bin': 'application/octet-stream'}

    def end_headers(self):
        self.send_header('Cache-Control', 'no-store')
        super().end_headers()

    def do_POST(self):
        m = re.fullmatch(r'/save/([\w.-]+)', self.path)
        if '--save' not in sys.argv or not m:
            return self.send_error(403)
        os.makedirs(ROOT + '/build/tmp', exist_ok=True)
        with open(ROOT + '/build/tmp/' + m[1], 'wb') as h:
            h.write(self.rfile.read(int(self.headers['Content-Length'])))
        self.send_response(204); self.end_headers()

    def log_message(self, *a):
        pass


class Server(http.server.ThreadingHTTPServer):
    request_queue_size = 128                 # 默认只有 5，几个页面同时打开时会拒绝连接


if __name__ == '__main__':
    port = next((int(a) for a in sys.argv[1:] if a.isdigit()), 8123)
    print('http://localhost:%d    Ctrl+C to stop' % port, flush=True)
    Server(('127.0.0.1', port), functools.partial(Handler, directory=ROOT)).serve_forever()
