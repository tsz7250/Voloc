"""Desktop scores screen candidates; phone RTF/latency remain a separate gate."""
import json
import statistics
import sys
from pathlib import Path


def assess(rows, mode):
    failures = []
    for language in ('zh', 'yue', 'en'):
        for scene in ('clean', 'fan', 'tv'):
            groups = {}
            for candidate in ('raw', mode):
                group = [r for r in rows if r['language'] == language
                         and r['scene'] == scene and r['mode'] == candidate]
                if (len(group) != 3 or {r['repeat'] for r in group} != {1, 2, 3}
                        or any(r['status'] != 'ok' for r in group)):
                    failures.append(f'{language}/{scene}/{candidate}: incomplete')
                    continue
                groups[candidate] = {key: statistics.median(r[key] for r in group)
                                     for key in ('error_rate', 'insertion_rate', 'deletion_rate')}
            if len(groups) != 2:
                continue
            raw, processed = groups['raw'], groups[mode]
            baseline = raw['error_rate']
            limit = baseline * .95 if scene == 'fan' else baseline
            if scene == 'fan' and baseline == 0:
                failures.append(f'{language}/{scene}: raw has zero errors; improvement unproven')
            elif processed['error_rate'] > limit + 1e-12:
                failures.append(f'{language}/{scene}: error rate {processed["error_rate"]:.4f} > {limit:.4f}')
            for key in ('insertion_rate', 'deletion_rate'):
                if processed[key] > raw[key] + 1e-12:
                    failures.append(f'{language}/{scene}: {key} increased')
    return failures


if __name__ == '__main__':
    rows = json.loads(Path(sys.argv[1]).read_text(encoding='utf-8-sig'))
    for mode in ('system', 'dpdfnet'):
        failures = assess(rows, mode)
        print(f'{mode}: {"INCOMPLETE/FAIL" if failures else "ACCURACY PASS"}')
        for failure in failures:
            print(f'  {failure}')
    print('Device gate PENDING: lowest-end Android/iPhone total RTF < 1; '
          'each DPDFNet segment added latency <= 1s. Desktop timings cannot certify this.')
