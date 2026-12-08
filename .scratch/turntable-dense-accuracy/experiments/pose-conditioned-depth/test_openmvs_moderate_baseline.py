import unittest

from openmvs_moderate_baseline import neighbor_plans, summarize_trials


class OpenMVSModerateBaselineTest(unittest.TestCase):
    def test_same_anchor_and_two_sources_across_zero_without_crossing_holdout(self):
        angles = dict(zip('abcdefghijklmnopq',
                          (126, 131, 136, 141, 146, 151, 350, 355, 0, 5, 10, 15, 20, 55, 60, 65, 75)))
        split = {'training': list(angles)[:-1], 'held_out': ['q'], 'angles_degrees': angles,
                 'sector_start_degrees': 75., 'sector_width_degrees': 50.}
        plans = neighbor_plans(split)

        self.assertEqual(plans['local']['i'], ['h', 'j'])
        self.assertEqual(plans['moderate']['i'], ['h', 'l'])
        self.assertEqual(plans['moderate-reverse']['i'], ['l', 'h'])
        self.assertEqual(plans['local']['a'], ['b', 'c'])
        self.assertEqual(plans['moderate']['a'], ['b', 'd'])
        self.assertEqual(plans['local']['p'], ['o', 'n'])
        self.assertEqual(plans['moderate']['p'], ['o', 'n'])
        for name in split['training']:
            self.assertEqual(plans['local'][name][0], plans['moderate'][name][0])
            self.assertEqual(plans['moderate'][name][::-1], plans['moderate-reverse'][name])
            self.assertNotIn('q', plans['moderate'][name])

        split['training'].append('q')
        with self.assertRaisesRegex(ValueError, 'holdout'):
            neighbor_plans(split)

    def test_pairing_excludes_missing_rays_and_rejects_a_changed_lattice(self):
        def sample(depths):
            return {'estimation': {'input_sha256': 'same'}, 'lattice_seed_sha256': 'same',
                    'fusion': {'grid': [10, 10, 10], 'active': 40},
                    'rays': [dict(frame='held', pixel=[i, 9], reference=2., mesh=d,
                                  raw_frontmost=d, raw_nearest=d) for i, d in enumerate(depths)]}

        a, b = sample([2.125, 5.]), sample([2.25, None])
        paired = summarize_trials({'local': a, 'moderate': b})['mesh']
        self.assertEqual(paired['paired'], 1)
        self.assertEqual(paired['variants']['local']['matched'], 2)
        self.assertEqual(paired['variants']['local']['p90'], .125)
        self.assertEqual(paired['variants']['moderate']['p90'], .25)
        b['fusion']['active'] -= 1
        with self.assertRaisesRegex(ValueError, 'lattice'):
            summarize_trials({'local': a, 'moderate': b})
