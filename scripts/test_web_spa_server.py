import importlib.util
import pathlib
import socket
import sys
import tempfile
import threading
import time
import unittest
import urllib.request


class WebServerTest(unittest.TestCase):
    def test_idle_browser_connection_does_not_block_page_or_spa_route(self):
        with tempfile.TemporaryDirectory() as directory:
            pathlib.Path(directory, 'index.html').write_text('yanji-ready', encoding='utf-8')
            spec = importlib.util.spec_from_file_location('web_server', pathlib.Path(__file__).with_name('web-spa-server.py'))
            module = importlib.util.module_from_spec(spec)
            original_args = sys.argv
            try:
                sys.argv = ['web-spa-server.py', directory, '0']
                spec.loader.exec_module(module)
            finally:
                sys.argv = original_args
            with module.ReusableTCPServer(('127.0.0.1', 0), module.SpaHandler) as server:
                worker = threading.Thread(target=server.serve_forever, daemon=True)
                worker.start()
                port = server.server_address[1]
                idle = socket.create_connection(('127.0.0.1', port), timeout=2)
                try:
                    time.sleep(0.1)
                    client = urllib.request.build_opener(urllib.request.ProxyHandler({}))
                    for route in ('/', '/work?tab=reports'):
                        with client.open(f'http://127.0.0.1:{port}{route}', timeout=2) as response:
                            self.assertEqual(response.status, 200)
                            self.assertEqual(response.read(), b'yanji-ready')
                finally:
                    idle.close()
                    server.shutdown()
                    worker.join(timeout=3)


if __name__ == '__main__':
    unittest.main()
