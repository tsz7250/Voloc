"""Levenshtein CER/WER; rates are fractions, not percentages."""
import argparse
import json
import re
from pathlib import Path

from opencc import OpenCC


def normalize(text, language):
    text = re.sub(r'\[\d{1,2}:\d{2}(?::\d{2})?(?:\.\d+)?\]', ' ', text)
    if language == 'en':
        return re.findall(r"[a-z0-9]+(?:'[a-z]+)*", text.lower().replace('’', "'"))
    text = OpenCC('t2s').convert(text)
    text = re.sub(r'[0-9]', lambda m: '零一二三四五六七八九'[int(m[0])], text)
    # Keep Latin letters in mixed speech instead of silently discarding errors.
    return re.findall(r'[\u4e00-\u9fff\u3040-\u30ff\u31f0-\u31ff\uac00-\ud7af a-z]',
                      text.lower().replace(' ', ''))


def edit_counts(reference, hypothesis):
    # Each cell carries (distance, substitutions, deletions, insertions).
    # Ties prefer diagonal, then deletion, then insertion, deterministically.
    row = [(j, 0, 0, j) for j in range(len(hypothesis) + 1)]
    for i, ref in enumerate(reference, 1):
        previous, row = row, [(i, 0, i, 0)]
        for j, hyp in enumerate(hypothesis, 1):
            cost, s, d, ins = previous[j - 1]
            diagonal = (cost + (ref != hyp), s + (ref != hyp), d, ins)
            cost, s, d, ins = previous[j]
            deletion = (cost + 1, s, d + 1, ins)
            cost, s, d, ins = row[-1]
            insertion = (cost + 1, s, d, ins + 1)
            row.append(min((diagonal, deletion, insertion), key=lambda x: x[0]))
    return row[-1][1:]


def score(reference, hypothesis, language):
    ref, hyp = normalize(reference, language), normalize(hypothesis, language)
    if not ref:
        raise ValueError('Reference contains no scoring units')
    s, d, i = edit_counts(ref, hyp)
    return dict(metric='WER' if language == 'en' else 'CER', n=len(ref),
                substitutions=s, deletions=d, insertions=i,
                error_rate=(s + d + i) / len(ref),
                deletion_rate=d / len(ref), insertion_rate=i / len(ref))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('reference', type=Path)
    parser.add_argument('hypothesis', type=Path)
    parser.add_argument('--lang', choices=['zh', 'yue', 'en'])
    parser.add_argument('--json', action='store_true')
    args = parser.parse_args()
    reference = args.reference.read_text(encoding='utf-8-sig')
    hypothesis = args.hypothesis.read_text(encoding='utf-8-sig')
    language = args.lang or ('zh' if re.search(r'[\u4e00-\u9fff]', reference) else 'en')
    result = score(reference, hypothesis, language)
    if args.json:
        print(json.dumps(result))
    else:
        print(f"{result['metric']}={result['error_rate']:.2%} "
              f"N={result['n']} S={result['substitutions']} "
              f"D={result['deletions']} I={result['insertions']}")


if __name__ == '__main__':
    main()
