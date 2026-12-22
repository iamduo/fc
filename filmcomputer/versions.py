"""Human-readable stock revisions supplement the exact renderer hash in a recipe."""
from functools import lru_cache
import json
from pathlib import Path


@lru_cache(maxsize=1)
def history():
    return json.loads(Path(__file__).with_name('stock_versions.json').read_text())


def stock_revision(stock, renderer):
    for entry in history()[stock]:
        if entry['reference_sha256']==renderer:
            return entry['revision']
    # An experimental render must never inherit the name of the released fit.
    return f'{stock}-unregistered-{renderer[:12]}'


# Earlier detail paths are unchanged for recipes without the new lens filters, negative stocks or v3 slides.
LAB_REPLAY = {
    '6cd6012a96432a39581e08f6d204fae4331fb66563fa91f7f32b3092c97cdb85':
        '6681d1792827cde5b8ca309983ceca48a1464c0cb574cbe5a1384ef4aa9eb8d6',
    '9494c64abf2f37d7c8126fe1f5126436f324e9c89d1824b495a6d631ecb54cd7':
        '6681d1792827cde5b8ca309983ceca48a1464c0cb574cbe5a1384ef4aa9eb8d6',
    '82e46bcb5d130e4f510e84f8fd76ae13bd618ee16caad0c0f89d16b96dd89c43':
        '6681d1792827cde5b8ca309983ceca48a1464c0cb574cbe5a1384ef4aa9eb8d6',
    '5b828f0b95ac65e370938584f81a7c98c8505b0b7dd116096db1c486d46077b8':
        '6681d1792827cde5b8ca309983ceca48a1464c0cb574cbe5a1384ef4aa9eb8d6',
    '8c3ea48ff972c7c6a94c1dcdb391c8036572b12b6e1f6338334777a22a076adb':
        '6681d1792827cde5b8ca309983ceca48a1464c0cb574cbe5a1384ef4aa9eb8d6',
    '8b4695728cb494e9514269555975794fa07ea7b38b87f38a83a25f31d35f945c':
        '6681d1792827cde5b8ca309983ceca48a1464c0cb574cbe5a1384ef4aa9eb8d6',
    '91baca2a074bce6d3fa2d56c155ba79b6ccef01729322fdb0569b03e73d1fe64':
        '6681d1792827cde5b8ca309983ceca48a1464c0cb574cbe5a1384ef4aa9eb8d6',
    '1e71b079d1dcab714dcad08af910d5437d8d069f71ac859814de429fbf8df283':
        '6681d1792827cde5b8ca309983ceca48a1464c0cb574cbe5a1384ef4aa9eb8d6',
}
