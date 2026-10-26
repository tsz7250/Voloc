# 合併 yue(auto).txt 與模型轉錄 → 逐字稿基準（簡體規範化、去標點）
# 規則:
#   1. 兩邊先 OpenCC t2s + 去標點空白
#   2. 逐塊對齊: 區塊任一側含 >=4 連續英文字母 → 取字母較多的一側(英文專名)
#      否則取模型側(兩模型共識 99.8%)
#   3. 輸出 yue-verbatim-norm.txt + 差異統計
import io
import re
import sys
from difflib import SequenceMatcher

from opencc import OpenCC

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8')
cc = OpenCC('t2s')


def norm(t: str) -> str:
    t = cc.convert(t)
    return re.sub(r'[^\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7afA-Za-z0-9]', '', t)


def latin_len(s: str) -> int:
    return len(re.findall(r'[A-Za-z]', s))


auto = norm(open('test_audio/yue(auto).txt', encoding='utf-8').read())
model = norm(open('test_audio/transcript-yue-dedicated.txt', encoding='utf-8').read())
sm = SequenceMatcher(None, auto, model, autojunk=False)

out = []
stats = {'auto_won': 0, 'model_won': 0, 'equal': 0}
for tag, i1, i2, j1, j2 in sm.get_opcodes():
    fa, fb = auto[i1:i2], model[j1:j2]
    if tag == 'equal':
        out.append(fa)
        stats['equal'] += len(fa)
        continue
    if latin_len(fa) >= 4 or latin_len(fb) >= 4:
        # 英文專名: 取字母多的一側(較完整)
        pick, who = (fa, 'auto') if latin_len(fa) >= latin_len(fb) else (fb, 'model')
        out.append(pick)
        stats[f'{who}_won'] += len(pick)
    else:
        out.append(fb)  # 模型共識
        stats['model_won'] += len(fb)

merged = ''.join(out)
open('test_audio/yue-verbatim-norm.txt', 'w', encoding='utf-8').write(merged)
print(f"merged={len(merged)} chars  {stats}")
print(f"auto={len(auto)} model={len(model)}")
