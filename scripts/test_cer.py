import unittest

from cer import edit_counts, normalize, score


class ScoreTest(unittest.TestCase):
    def test_counts(self):
        self.assertEqual(edit_counts('abc', 'axc'), (1, 0, 0))
        self.assertEqual(edit_counts('abc', 'ac'), (0, 1, 0))
        self.assertEqual(edit_counts('abc', 'abxc'), (0, 0, 1))
        self.assertEqual(edit_counts('', 'abc'), (0, 0, 3))
        self.assertEqual(edit_counts('abc', ''), (0, 3, 0))

    def test_normalization(self):
        self.assertEqual(score('[00:02] 藝術，2026年。', '艺术二零二六年', 'zh')['error_rate'], 0)
        self.assertEqual(normalize("[01:02:03] It's 12!", 'en'), ["it's", '12'])
        self.assertGreater(score('藝術 crossing', '藝術', 'zh')['deletions'], 0)

    def test_denominator_and_empty(self):
        self.assertEqual(score('one two', 'one three four', 'en')['error_rate'], 1)
        self.assertEqual(score('one', 'one two three', 'en')['error_rate'], 2)
        with self.assertRaises(ValueError):
            score('', 'anything', 'en')


if __name__ == '__main__':
    unittest.main()
