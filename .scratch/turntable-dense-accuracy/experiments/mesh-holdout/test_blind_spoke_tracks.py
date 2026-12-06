import unittest

import cv2
import numpy as np

from blind_spoke_tracks import anchor_clusters, check_triplet, select_regions, track_regions, verified_frame_matches


class BlindSpokeTracksTest(unittest.TestCase):
    def test_selects_one_rgb_corner_per_region_and_keeps_textureless_region(self):
        image = np.zeros((64, 64), np.uint8)
        cv2.rectangle(image, (10, 10), (21, 21), 230, -1)
        mask = np.zeros(image.shape, bool)
        mask[8:24, 8:24] = True
        mask[39:44, 39:44] = True
        selected = select_regions(image, mask)
        self.assertEqual(len(selected), 2)
        self.assertEqual([r['region_pixels'] for r in selected], [256, 25])
        self.assertTrue(mask[selected[0]['start'][1], selected[0]['start'][0]])
        self.assertIsNone(selected[1]['start'])

    def test_sensitivity_can_offer_weak_corners_to_the_same_tracker(self):
        image = np.zeros((64, 64), np.uint8)
        cv2.rectangle(image, (10, 10), (21, 21), 230, -1)
        cv2.rectangle(image, (35, 35), (43, 43), 12, -1)
        mask = np.zeros(image.shape, bool)
        mask[8:24, 8:24] = True
        mask[33:46, 33:46] = True
        self.assertIsNone(select_regions(image, mask)[1]['start'])
        self.assertIsNotNone(select_regions(image, mask, all_positive_corners=True)[1]['start'])

    def test_checks_both_held_out_anchors_and_keeps_failures_in_the_result(self):
        image = np.random.default_rng(17).integers(0, 256, (96, 96), dtype=np.uint8)
        images = [cv2.warpAffine(image, np.float32([[1, 0, 2 * i], [0, 1, i]]), (96, 96))
                  for i in range(5)]
        regions = [{'region': 1, 'start': [48, 48]}, {'region': 2, 'start': None}]
        rows = track_regions(images, 2, regions)
        self.assertEqual([r['status'] for r in rows], ['rgb_accepted', 'no_corner'])
        np.testing.assert_allclose(rows[0]['anchor_start']['endpoint'], [44, 46], atol=.15)
        np.testing.assert_allclose(rows[0]['anchor_end']['endpoint'], [52, 50], atol=.15)
        stationary = track_regions([image] * len(images), 2, regions)
        self.assertEqual(stationary[0]['status'], 'low_anchor_motion')

    def test_deduplicates_only_at_both_anchors_and_does_not_chain_matches(self):
        def row(track_id, left, right):
            return {'id': track_id, 'status': 'rgb_accepted',
                    'anchor_start': {'endpoint': [left, 0]}, 'anchor_end': {'endpoint': [right, 0]}}

        self.assertEqual(anchor_clusters([
            row('a', 0, 0), row('b', 1.3, 1.3), row('c', 2.6, 2.6), row('d', 1., 4.8),
            {'id': 'e', 'status': 'no_corner'},
        ]), [['a', 'b'], ['c'], ['d']])

    def test_video_alignment_checks_matching_pixels_not_the_hinted_index(self):
        video = {i: np.full((96, 96), i * 10, np.uint8) for i in range(8)}
        saved = [video[2] + 1, video[5] + 1]
        matches = verified_frame_matches(saved, video, [3, 4])
        self.assertEqual([m['video_index'] for m in matches], [2, 5])
        ambiguous = dict(video)
        ambiguous[3] = video[2].copy()
        with self.assertRaisesRegex(ValueError, 'unambiguous'):
            verified_frame_matches(saved, ambiguous, [3, 4])

    def test_triplet_checks_source_not_used_to_triangulate(self):
        k = np.diag([100., 100., 1.])
        cameras = [(np.eye(3), np.array([offset, 0., 0.]), k) for offset in (1., 0., -1.)]
        self.assertEqual(check_triplet(cameras, [[20., 0.], [0., 0.], [-20., 0.]])['status'], 'pose_agreement')
        failed = check_triplet(cameras, [[20., 0.], [3., 0.], [-20., 0.]])
        self.assertEqual(failed['status'], 'reprojection_mismatch')
        self.assertAlmostEqual(failed['error_px'][1], 3.)


if __name__ == '__main__':
    unittest.main()
