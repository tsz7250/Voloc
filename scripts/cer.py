# 準確度比對：字幕 vs 轉錄。中文→字級 CER（統一簡體）；英文→詞級 WER。
# 用法: python scripts/cer.py <reference.txt> <hypothesis.txt>
import io
import re
import sys
from difflib import SequenceMatcher

from opencc import OpenCC

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8')

ref = open(sys.argv[1], encoding='utf-8').read()
hyp = open(sys.argv[2], encoding='utf-8').read()
cc = OpenCC('t2s')


def norm_cjk(t: str) -> str:
    # 阿拉伯數字 → 漢字(逐位):ref 常用「2026年」,模型輸出「二零二六年」,
    # 直接剝掉非 CJK 會把 ref 的數字整段變錯(逐位近似,「10月」讀「十」仍算小差)。
    t = re.sub(r'[0-9]', lambda m: '零一二三四五六七八九'[int(m.group())], t)
    # 漢字＋假名＋韓文（日/韓逐字比較需要）
    return re.sub(r'[^\u4e00-\u9fff\u3040-\u30ff\u31f0-\u31ff\uac00-\ud7af]',
                  '', cc.convert(t))


def norm_words(t: str) -> list:
    t = re.sub(r'\[[^\]]*\]', ' ', t)  # [MUSIC] etc.
    t = re.sub(r"[^a-z' ]", ' ', t.lower())
    return t.split()


if re.search(r'[\u4e00-\u9fff]', ref):
    r, h = norm_cjk(ref), norm_cjk(hyp)
    unit = '字'
else:
    r, h = norm_words(ref), norm_words(hyp)
    unit = '詞'

ratio = SequenceMatcher(None, r, h).ratio()
print(f'{sys.argv[1]} vs {sys.argv[2]}: ref={len(r)} {unit}  hyp={len(h)} {unit}  '
      f'相似度={ratio * 100:.1f}%  (≈{"WER" if unit == "詞" else "CER"} {100 - ratio * 100:.1f}%)')
