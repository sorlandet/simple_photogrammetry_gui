import unittest

from cross_sector_patch import transfer_counts, validate_holdout


class CrossSectorPatchTest(unittest.TestCase):
    def test_frozen_threshold_does_not_reject_unscored_source_pixels(self):
        self.assertEqual(transfer_counts([-.3, .4, float("nan")], 5, -.2),
                         {"all": 5, "scored": 2, "unscored": 3, "rejected": 1, "scored_kept": 1})

    def test_a_training_image_cannot_define_an_evaluation_region(self):
        split = {"training": ["a"], "held_out": ["b"]}
        validate_holdout(split, {"b": {}})
        with self.assertRaisesRegex(ValueError, "held out"):
            validate_holdout(split, {"a": {}})
