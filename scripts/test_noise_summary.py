import unittest
from summarize_noise import assess


class GateTest(unittest.TestCase):
    def rows(self):
        return [dict(language=lang, scene=scene, mode=mode, repeat=repeat,
                     status='ok', error_rate=.09 if mode == 'dpdfnet' else .1,
                     insertion_rate=.01, deletion_rate=.02)
                for lang in ('zh', 'yue', 'en') for scene in ('clean', 'fan', 'tv')
                for mode in ('raw', 'dpdfnet') for repeat in (1, 2, 3)]

    def test_pass_and_incomplete(self):
        rows = self.rows()
        self.assertEqual(assess(rows, 'dpdfnet'), [])
        self.assertTrue(assess(rows[:-1], 'dpdfnet'))

    def test_one_language_regression_blocks_average_win(self):
        rows = self.rows()
        for row in rows:
            if row['language'] == 'yue' and row['scene'] == 'clean' and row['mode'] == 'dpdfnet':
                row['error_rate'] = .11
        self.assertTrue(assess(rows, 'dpdfnet'))

    def test_deletions_and_zero_baseline(self):
        for key in ('insertion_rate', 'deletion_rate'):
            rows = self.rows()
            for row in rows:
                if row['mode'] == 'dpdfnet': row[key] = .03
            self.assertTrue(assess(rows, 'dpdfnet'))
        rows = self.rows()
        for row in rows: row['error_rate'] = 0
        self.assertTrue(assess(rows, 'dpdfnet'))


if __name__ == '__main__':
    unittest.main()
