import unittest

import numpy as np

from depth_ray_layers import DepthView, front_layer_override, ray_layers, supported_at


class DepthRayLayersTest(unittest.TestCase):
    def test_resolves_two_planes_supported_by_separate_batches_and_sectors(self):
        k = np.array([[2., 0., 2.], [0., 2., 2.], [0., 0., 1.]])
        projection = np.column_stack((k, np.zeros(3)))
        views = [DepthView(name, angle, batch, projection, np.full((5, 5), depth))
                 for name, angle, batch, depth in [('a', 3, 0, 1.), ('b', 83, 1, 1.),
                                                   ('c', 163, 2, 1.25), ('d', 244, 3, 1.25)]]
        levels = np.linspace(.875, 1.375, 129)
        roots, layers = ray_layers(np.zeros(3), np.array([0., 0., 1.]), levels, views)
        self.assertEqual(roots, {'a': [1.], 'b': [1.], 'c': [1.25], 'd': [1.25]})
        self.assertEqual([layer['depth'] for layer in layers], [1., 1.25])
        self.assertEqual([layer['views'] for layer in layers], [['a', 'b'], ['c', 'd']])

    def test_witness_cannot_be_confirmed_by_its_own_batch(self):
        views = [DepthView(name, angle, batch, None, None)
                 for name, angle, batch in [('source', 3, 0), ('mate', 123, 0),
                                             ('external', 253, 1), ('adjacent', 330, 2)]]
        roots = {view.name: [1.] for view in views}
        self.assertEqual(supported_at(1., views, roots, exclude_batch=0), ['external', 'adjacent'])
        roots['adjacent'] = [1.1]
        self.assertEqual(supported_at(1., views, roots, exclude_batch=0), [])
        views = [views[0], views[1]]
        self.assertEqual(supported_at(1., views, roots), [])
        self.assertEqual(supported_at(1., views, roots, distinct_batches=False), ['source', 'mate'])

    def test_does_not_invent_a_surface_at_a_gap_or_depth_step(self):
        projection = np.array([[2., 0., 0., 0.], [0., 2., 0., 0.], [0., 0., 1., 0.]])
        levels = np.linspace(1., 2., 129)
        center, direction = np.array([1.5, 0., 0.]), np.array([0., 1., 1.])
        for near in (0., 1.):
            with self.subTest(near=near):
                depth = np.tile([near, near, 2., 2., 2.], (5, 1))
                views = [DepthView('a', 0, 0, projection, depth), DepthView('b', 100, 1, projection, depth)]
                diagnostics = {}
                roots, layers = ray_layers(center, direction, levels, views, diagnostics=diagnostics)
                self.assertEqual(roots, {'a': [], 'b': []})
                self.assertEqual(layers, [])
                kind = 'invalid_stencils' if not near else 'jump_stencils'
                self.assertGreater(diagnostics['a'][kind], 0)

    def test_two_layer_replay_requires_a_supported_base_and_disjoint_batch_pairs(self):
        views = [DepthView(name, angle, batch, None, None)
                 for name, angle, batch in [('a', 3, 0), ('b', 83, 1), ('c', 163, 2), ('d', 244, 3)]]
        a = dict(depth=1., start=.991, end=1.008, views=['a', 'b'])
        b = dict(depth=1.2, start=1.194, end=1.207, views=['c', 'd'])
        self.assertEqual(front_layer_override(1.201, [a, b], views), 1.)
        self.assertIsNone(front_layer_override(1.14, [a, b], views))
        self.assertIsNone(front_layer_override(1.201, [a, dict(b, views=['b', 'c'])], views))
        self.assertIsNone(front_layer_override(1.201, [dict(a, end=1.189), b], views))
