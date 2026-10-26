# 文字比對工具（產生精簡差異報告供人工裁決）
# 用法:
#   python scripts/align_texts.py diff <a.txt> <b.txt> [minlen]   # a/b 逐字差異區塊
#   python scripts/align_texts.py cover <ref.txt> <hyp.txt> [minlen]  # ref 中沒有對應到 hyp 的區段
import io
import re
import sys
from difflib import SequenceMatcher

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8')


def norm(t: str) -> str:
    # 去空白與標點，只留內容字元（中英數）
    return re.sub(r'[^\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7afA-Za-z0-9]', '', t)


def main() -> None:
    mode, a_path, b_path = sys.argv[1], sys.argv[2], sys.argv[3]
    minlen = int(sys.argv[4]) if len(sys.argv) > 4 else 4
    a_raw = open(a_path, encoding='utf-8').read()
    b_raw = open(b_path, encoding='utf-8').read()
    a, b = norm(a_raw), norm(b_raw)
    sm = SequenceMatcher(None, a, b, autojunk=False)
    blocks = 0
    for tag, i1, i2, j1, j2 in sm.get_opcodes():
        if tag == 'equal':
            continue
        frag_a, frag_b = a[i1:i2], b[j1:j2]
        if len(frag_a) < minlen and len(frag_b) < minlen:
            continue
        blocks += 1
        ctx_a = a[max(0, i1 - 8):i1]
        ctx_b = a[i2:i2 + 8]
        print(f'[{blocks}] @{i1} {tag}')
        print(f'  A({len(frag_a)}): {frag_a}')
        if frag_b:
            print(f'  B({len(frag_b)}): {frag_b}')
    print(f'--- {blocks} blocks; A={len(a)} B={len(b)} chars; ratio={sm.ratio()*100:.2f}%')


if __name__ == '__main__':
    main()
