import unittest

from openmvs_neighbor_width import neighbor_profiles
from heldout_pose_depth import validate_openmvs_trial


class OpenMVSNeighborWidthTest(unittest.TestCase):
    def test_profiles_keep_two_sources_and_use_shortest_separation_across_zero(self):
        split = {'training': ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i'],
                 'training_triplets': [['a', 'b', 'c'], ['d', 'e', 'f'], ['g', 'h', 'i']],
                 'held_out': ['withheld'], 'angles_degrees': dict(zip(
                     ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'withheld'],
                     [315, 320, 325, 5, 10, 15, 120, 125, 130, 319]))}

        mixed, wide = neighbor_profiles(split)

        self.assertEqual(mixed['b'], ['a', 'd'])
        self.assertEqual(wide['b'], ['d', 'e'])
        self.assertEqual(mixed['e'], ['d', 'c'])
        self.assertEqual(wide['e'], ['c', 'b'])
        for plan in (mixed, wide):
            self.assertEqual(set(plan), set(split['training']))
            self.assertTrue(all(len(set(row)) == 2 and 'withheld' not in row and reference not in row
                                for reference, row in plan.items()))

        split['held_out'].append('e')
        with self.assertRaisesRegex(ValueError, 'training'):
            neighbor_profiles(split)

    def test_report_rejects_missing_or_different_dmap_sources(self):
        allowed = {'a': 1, 'b': 2, 'c': 3}
        requested = {'a': ['b', 'c'], 'b': ['a', 'c'], 'c': ['a', 'b']}
        used = {'a': [3, 2], 'b': [1, 3], 'c': [2, 1]}
        validate_openmvs_trial(requested, used, allowed)

        for altered in ([2], [2, 2], [1, 2]):
            with self.subTest(recorded_sources=altered), self.assertRaisesRegex(ValueError, 'neighbors'):
                validate_openmvs_trial(requested, {**used, 'a': altered}, allowed)
