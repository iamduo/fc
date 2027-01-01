"""Human-readable stock revisions supplement the exact renderer hash in a recipe."""
from functools import lru_cache
import json
from pathlib import Path


@lru_cache(maxsize=1)
def history():
    return json.loads(Path(__file__).with_name('stock_versions.json').read_text())


def stock_revision(stock, renderer):
    for entry in history().get(stock, ()):
        if entry['reference_sha256']==renderer:
            return entry['revision']
    # An experimental render must never inherit the name of the released fit.
    return f'{stock}-unregistered-{renderer[:12]}'


# Stock Lab fingerprints include detail.py. Adding the separate Natural
# branch left earlier virtual stocks and their crop renderer unchanged.
_CURRENT_LAB = 'cc4021dbbba1b181d11f6e354efaa60dd35eca426e253edf589ca1cb149b55d1'
LAB_REPLAY = {
    '62fbe322955e07dadf0127cb8189bd6ca37dd52fee67879c90ad22ca19b1947e': _CURRENT_LAB,
    'f0c51992a335499af9762d82a5d3044daaeaa503ca0a3d6b7bcf38cb4432f7ac': _CURRENT_LAB,
    'a087794629ee1eb3874650b746fa981170136bf45095088d7ed011358d1cefd6': _CURRENT_LAB,
    'ff8bab182d72821d5d560302a273ff9a3f24dfea5a34a5e38670a7376beb3c69': _CURRENT_LAB,
    'f7556176e3a8c112b23e42b30d4eba7a216c67c1eba39805891fbb249541db55': _CURRENT_LAB,
    '8bbfc4aaa5e48cdd6af01ffc831416d3627dc4cdca0d4f10465324277fea4e5b': _CURRENT_LAB,
    '6cd6012a96432a39581e08f6d204fae4331fb66563fa91f7f32b3092c97cdb85': _CURRENT_LAB,
    '9494c64abf2f37d7c8126fe1f5126436f324e9c89d1824b495a6d631ecb54cd7': _CURRENT_LAB,
    '82e46bcb5d130e4f510e84f8fd76ae13bd618ee16caad0c0f89d16b96dd89c43': _CURRENT_LAB,
    '5b828f0b95ac65e370938584f81a7c98c8505b0b7dd116096db1c486d46077b8': _CURRENT_LAB,
    '8c3ea48ff972c7c6a94c1dcdb391c8036572b12b6e1f6338334777a22a076adb': _CURRENT_LAB,
    '8b4695728cb494e9514269555975794fa07ea7b38b87f38a83a25f31d35f945c': _CURRENT_LAB,
    '91baca2a074bce6d3fa2d56c155ba79b6ccef01729322fdb0569b03e73d1fe64': _CURRENT_LAB,
    '1e71b079d1dcab714dcad08af910d5437d8d069f71ac859814de429fbf8df283': _CURRENT_LAB,
    '806950637958461c7d07f1a291a26e3e7ee3fc13b2f66f3f3f8a31db6d332f2f': _CURRENT_LAB,
    'cfaae7458517811331fc6bcd15a40db7f7b9acdf72d8b20c0cc800435b94a478': _CURRENT_LAB,
    '9087570a5fdeac3191533db10f8ad3ea14e3d1c3ed733fe21ee6bef554bd6598': _CURRENT_LAB,
    '8e8d5537fb42e3de57dc71341ff1dad3566a915c41fc65e63da643644f50d154': _CURRENT_LAB,
}
