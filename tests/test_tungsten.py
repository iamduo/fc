"""Offline checks for the separate CineStill study. No photo or network required."""
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image
import tifffile

from filmcomputer import photo
from research.tungsten import (aperture, chemistry as chem, clusters, coupled, design, enlargement,
                               exposure, grain_window, halation, identity, illumination, interaction,
                               measure, negative, prepare, proof, source, transport)
from research.tungsten.__main__ import main


class StudyBoundary(unittest.TestCase):
    def test_released_entry_is_last_and_research_is_separate(self):
        data = json.loads((identity.ROOT/"filmcomputer/stock_versions.json").read_text())["cinestill800t"]
        self.assertEqual(data[-1]["revision"], "cinestill800t-v7")
        self.assertIn("cinestill800t-v6", [e["revision"] for e in data])
        self.assertIn("cinestill800t-v5", [e["revision"] for e in data])
        experiments = [x for x in data if x["revision"].startswith("cinestill800t-independent-")]
        self.assertEqual(len(experiments), 8)
        self.assertEqual(len({e["reference_sha256"] for e in experiments}), 8)
        for item in experiments:
            self.assertEqual(item["status"], "research_only")
            self.assertIsNone(item["accelerated_sha256"])
            self.assertEqual(item["profiles"], {k: v[0] for k, v in source.CORE.items()})
            self.assertTrue(all(item[k] for k in ("uncertainty", "change", "evidence", "date")))

    def test_unsupported_settings(self):
        for opts in [dict(seed=-1), dict(seed=True), dict(ev=float("nan")), dict(halation=-1.),
                     dict(gate_mm=0.), dict(filter_code="81C"), dict(grain=3.)]:
            with self.assertRaises(ValueError):
                negative.Settings(**opts)
        with self.assertRaises(ValueError):
            identity.identity(9)
        with self.assertRaises(ValueError):
            illumination.read_lamp("LICA:unknown")
        with self.assertRaises(ValueError):
            exposure.separate(-np.ones((2, 2, 3)), np.empty((1, 1, 3)), 5.)

    def test_no_fetch_or_execution_on_unverified_input(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root/"5219.txt").write_bytes(b"invalid")
            with patch.object(source, "ROOT", root):
                with self.assertRaisesRegex(ValueError, "Changed source"):
                    source.checked("5219.txt")
                with self.assertRaises(FileNotFoundError):
                    source.checked("cs41.jpg")
            with patch.object(prepare, "ROOT", root):
                with self.assertRaisesRegex(ValueError, "Unexpected bytes"):
                    prepare.keep("5219.txt", b"x", "0"*64)
            self.assertEqual((root/"5219.txt").read_bytes(), b"invalid")

    def test_measurement_boundaries_and_observer(self):
        with TemporaryDirectory() as tmp:
            p = Path(tmp)/"test.csv"
            for values in ["380,0\n780,0", "400,1\n780,1", "380,1\n380,1\n780,1", "380,-1\n780,2"]:
                p.write_text(values)
                with self.assertRaises(ValueError):
                    illumination.read_measurement(p)
            p.write_text("380,1\n780,1")
            light = illumination.read_measurement(p)
            self.assertAlmostEqual(light @ chem.observer()[:, 1], 1.)
        np.testing.assert_allclose(chem.lamp("D55") @ illumination.receiver(), 1., atol=1.e-8)
        for name in ("LED-B1", "T3200"):
            matrix = illumination.reconstruct(chem.lamp(name))
            self.assertGreaterEqual(matrix.min(), 0.)
            rgb = exposure.vertices()[2]
            inner = rgb.min(axis=1) > .015
            np.testing.assert_allclose((matrix @ illumination.receiver())[inner], rgb[inner], atol=1.e-8)

    def test_solver_recovers_single_emitter(self):
        power = np.zeros(401)
        power[589-380] = 1.
        lamp = chem.illuminant(power)
        rgb = np.maximum(lamp @ illumination.receiver(), 0.)
        sensor = np.ones((401, 3)) + chem.observer()
        table = illumination.lookup(lamp, sensor)
        np.testing.assert_allclose(exposure.sample(rgb[None, :], table)[0], lamp @ sensor, atol=1.e-9)

    def test_lamp_fit_does_not_choose_a_source_using_red(self):
        from research.tungsten import halo_check as h

        green = np.exp(-h.R/220.)
        red = np.exp(-h.R/400.)
        alternate = np.exp(-h.R/130.)
        a = np.stack([red, green], -1)
        b = np.stack([alternate, np.exp(-h.R/155.)], -1)
        models = (np.stack([a, b]), [24., 60.], [5., 6.])
        for reference in (a, np.stack([alternate, green], -1)):
            for common in (None, models[0][..., 1]):
                fit = h.match(reference, models, common)
                self.assertEqual(fit["assumed_size_um"], 24.)
                self.assertEqual(fit["assumed_peak_ev"], 5.)
        self.assertAlmostEqual(h.crossing(red), 400.*np.log(5.), delta=.05)

    def test_supplied_neutral_preserves_luminance_and_rejects_clipped_patches(self):
        light = chem.lamp("T3200")
        color = np.array([.9, .8, .5])
        target = light @ illumination.receiver()
        gain = illumination.neutral_gain(color, light)
        np.testing.assert_allclose((color*gain) @ photo.REC2020_Y, color @ photo.REC2020_Y)
        np.testing.assert_allclose(color*gain/np.sum(color*gain), target/target.sum())
        frame = photo.Photo(Path("test.dng"), "0"*64, np.full((7, 9, 3), .2), {}, 0.)
        np.testing.assert_allclose(illumination.neutral_patch(frame, [1, 2, 4, 4]), .2)
        frame.rgb[2, 2, 0] = 1.
        with self.assertRaises(ValueError):
            illumination.neutral_patch(frame, [1, 2, 4, 4])
        with self.assertRaises(ValueError):
            illumination.adapter(6, neutral=[0, 0, 5, 5])

    def test_bayer_variance_and_saturation(self):
        from research.tungsten import sensor

        rng = np.random.default_rng(989)
        rows = np.repeat([100., 180., 370., 770., 1550., 3030., 6200., 12400.], 80)
        y = np.broadcast_to(rows[:, None], (640, 1000))
        noisy = (rng.poisson(y/25)*25 + rng.normal(0, 36, y.shape)).astype("f")
        gain, read = sensor.variance(noisy, 65535.)
        self.assertAlmostEqual(gain, 25., delta=3.)
        self.assertAlmostEqual(np.sqrt(read), 36., delta=10.)
        black = np.full((2, 2), 2000)
        white = np.full((2, 2), 65535)
        frame = np.tile(noisy.clip(-2000, 60000).astype(int) + 2000, (2, 2)).astype(np.uint16)
        frame[900:920, 270:300] = 65535
        frame[907, 287] = 64800
        keep = frame >= .97*white[0, 0]
        original = frame.copy()
        sensor.filter_mosaic(frame, black, white)
        np.testing.assert_array_equal(keep, frame >= .97*white[0, 0])
        np.testing.assert_array_equal(frame[keep], original[keep])
        self.assertLess(frame[:70].std(), original[:70].std())
        with self.assertRaises(ValueError):
            sensor.variance(np.zeros((128, 128), dtype="f"), 65535.)

    def test_bayer_noise_flat_and_edge(self):
        from research.tungsten import sensor

        params = np.full((4, 2), (80., 3600.))
        flat = np.full((4, 150, 180), 180., dtype="f")
        np.testing.assert_array_equal(sensor.shrink(flat, params), flat)
        rng = np.random.default_rng(59)
        flat[:, :, 90:] = 900.
        noisy = (rng.poisson(flat/80.)*80 + rng.normal(0., 60., flat.shape)).astype("f")
        reduced = sensor.shrink(noisy, params)
        for region in (np.s_[:, :, :60], np.s_[:, :, 87:94]):
            self.assertLess(np.std((reduced-flat)[region]), np.std((noisy-flat)[region]))

    def test_local_offline_page_preserves_labels_as_data(self):
        from research.tungsten import gallery

        with TemporaryDirectory() as tmp:
            folder = Path(tmp)
            attack = "</script><script>void 0</script>"
            gallery.package(folder, dict(samples=[dict(name=attack)]))
            rendered = (folder/"index.html").read_text()
            self.assertNotIn(attack, rendered)
            with self.assertRaises(FileExistsError):
                gallery.package(folder, {})
        with self.assertRaises(ValueError):
            gallery.label({"id": "../scene"})
        with self.assertRaises(ValueError):
            gallery.proof_paths(Path("test"), "../../photo")


@unittest.skipUnless(all((source.ROOT/name).is_file() for name in source.CORE),
                     "Prepare the pinned, external 800T study files for optical checks")
class IndependentStock(unittest.TestCase):
    def test_all_research_identities(self):
        for revision in range(1, 9):
            identity.registered(revision)

    def test_neutral_sensitometry_and_independent_reader(self):
        report = measure.chart()
        self.assertEqual(report["midpoints"], 60)
        self.assertLess(report["cs41"]["rms"], .001)
        for other in ("cs2", "cinema"):
            self.assertGreater(report[other]["rms"], .1)
        for material, target, tol in ((chem.film(), source.wedge(chem.POSITIONS), 1.e-8),
                                      (chem.paper(), chem.paper_curve(chem.paper().h), 1.e-4)):
            self.assertGreaterEqual(np.diff(material.loads, axis=0).min(), 0.)
            t = material.minimum + material.loads @ material.dye
            self.assertGreaterEqual(t.min(), 0.)
            reader = chem.reader("M" if material is chem.film() else "A")
            np.testing.assert_allclose(-np.log10(10.**-t @ reader), target, atol=tol)

    def test_gray_and_interimage(self):
        f = chem.film()
        h = np.full(3, chem.REFERENCE)
        neutral = np.broadcast_to(chem.POSITIONS[:, None], (21, 3))
        np.testing.assert_array_equal(interaction.effective(neutral), neutral)
        gray = chem.print_exact(f.develop(h), chem.enlarger(h))
        np.testing.assert_allclose(gray, .18, atol=1.e-10)
        rng = np.random.default_rng(41)
        stops = rng.uniform(-3.95, .99, (10, 40, 3))
        direct = f.develop(interaction.effective(stops))
        realized = interaction.interact(f.develop(stops))
        np.testing.assert_allclose(realized, direct, atol=1.e-7)
        self.assertLess(design.separation(interaction.INHIBITION).max(), 1.601)

    def test_backing_returns_flux_instead_of_duplicating_it(self):
        for module in (halation, transport):
            for value in (.5, 1., 2.):
                w = module.weights(value)
                self.assertGreaterEqual(w.min(), 0.)
                np.testing.assert_allclose(w.reshape(-1, 3, 3).sum(axis=1), module.weights(0.), atol=1.e-12)
            kernels = module.kernels(15.)
            np.testing.assert_allclose(kernels.sum((1, 2)), 1., atol=3.e-6)
            self.assertGreaterEqual(kernels.min(), 0.)
            np.testing.assert_allclose(kernels, kernels[:, ::-1, ::-1], atol=5.e-8)
        energy = (chem.lamp("T3200") @ transport.weights(1.)).reshape(3, 3)
        self.assertAlmostEqual(energy[1:, 0].sum(), .10305, places=4)

    def test_rgb_scale_black_and_known_lamp(self):
        rng = np.random.default_rng(738)
        rgb = np.vstack((np.zeros(3), np.eye(3), rng.random((128, 3))))
        light = chem.lamp("T3200")
        weights = transport.weights(1.)
        table = illumination.lookup(light, weights)
        signal = exposure.sample(rgb, table)
        np.testing.assert_allclose(exposure.sample(rgb*77., table), signal*77., atol=1.e-11)
        np.testing.assert_array_equal(signal[0], np.zeros(9))
        white = light @ illumination.receiver()
        np.testing.assert_allclose(exposure.sample(white[None, :], table)[0], light @ weights)
        self.assertIsNone(illumination.adapter(6))

    def test_coupled_exit_matches_independent_deflections_along_the_coating(self):
        from research.tungsten import detail

        # An angular deflection at z moves the exit by the remaining distance
        # times that deflection. Sum the first two moments of these independent
        # kicks directly, including a pupil focused on the reference plane.
        depth = transport.DEPTH
        pupil = 1. / (4 * transport.F_NUMBER * halation.INDEX)
        # Two-point Gauss integration is exact for the quadratic moment.
        lever = depth * (1. + np.array([-1., 1.]) / np.sqrt(3.)) / 2
        for sigma in detail.fit()[0, :2]:
            power = sigma**2 / (lever @ lever)
            slope_var = len(lever) * power + pupil**2
            covariance = power * lever.sum()
            shift, residual = coupled.conditional(sigma)
            self.assertAlmostEqual(shift * slope_var, covariance, places=12)
            self.assertAlmostEqual(shift**2 * slope_var + residual**2, sigma**2, places=12)
            self.assertGreater(shift, 0.)
            self.assertLess(residual, sigma)

    def test_coupled_paths_keep_spectral_mass_and_geometry(self):
        original = transport.paths()
        for plate, (old_r, old_flux) in ((False, original.boundary), (True, original.leaving)):
            mass = np.zeros(3)
            moment = np.zeros(3)
            for r, flux, sigma in coupled.incident(plate):
                mass += flux.sum(0)
                moment += (r**2 + 2*sigma**2) @ flux
            np.testing.assert_allclose(mass, old_flux.sum(0), rtol=1.e-12)
            self.assertTrue(np.all(moment > old_r**2 @ old_flux))
            pitch = 10.
            kernel = coupled.footprint(pitch, plate)
            coord = (np.arange(kernel.shape[1])-kernel.shape[1]//2)*pitch
            r2 = coord[:, None]**2 + coord**2
            moment_grid = (kernel*r2).sum((1, 2))
            # Bilinear deposition adds at most half a squared pixel to E[r²].
            self.assertTrue(np.all(np.abs(moment_grid - moment/mass) < .501*pitch**2))
        k = coupled.kernels(10.)
        self.assertGreaterEqual(k.min(), 0.)
        np.testing.assert_allclose(k.sum((1, 2)), 1., atol=3.e-6)
        np.testing.assert_allclose(k, k[:, ::-1, ::-1], atol=5.e-8)

    def test_r8_preserves_uniform_exposure_and_scales_without_a_threshold(self):
        rng = np.random.default_rng(800)
        cfg = negative.Settings()
        for pitch in (36000/11664., 36000/6016., 30.):
            flat = np.broadcast_to([.03, .42, 1.7], (67, 109, 3)).astype("f")
            np.testing.assert_allclose(coupled.expose(flat, pitch, cfg),
                                       transport.expose(flat, pitch, cfg), rtol=2.e-6)
        scene = rng.random((103, 81, 3), dtype="f")
        scene[5:63, 9:12] *= 25.
        off = negative.Settings(halation=0.)
        np.testing.assert_array_equal(coupled.expose(scene, 5., off), transport.expose(scene, 5., off))
        field = coupled.expose(scene, 5., cfg)
        self.assertGreater(np.max(np.abs(field - transport.expose(scene, 5., cfg))), 1.e-5)
        for factor in (.008, 10.):
            np.testing.assert_allclose(coupled.expose(scene*factor, 5., cfg),
                                       field*factor, rtol=5.e-6, atol=1.e-7)
        np.testing.assert_array_equal(coupled.expose(np.zeros_like(scene), 5., cfg), 0.)

    def test_r8_matches_ray_walk_without_sampling_the_renderer(self):
        from research.tungsten import ray_check

        check = ray_check.check(2**17, 32)
        np.testing.assert_allclose(check["r8_rms_um"], check["rms_um"], rtol=.01)
        self.assertLess(max(check["tail_fraction"]), .0001)
        critical = check["total_internal_reflection"]
        threshold = 1. / np.sqrt(halation.INDEX**2 - 1.)
        fraction = sum(np.sum(slope >= threshold) * share for slope, share in transport.rays())
        self.assertAlmostEqual(critical["incident_fraction"], fraction, delta=.003)
        profiles = check["same_spread_incident_fractions"]
        self.assertAlmostEqual(profiles["uniform"], fraction, delta=.5/transport.SAMPLES)
        self.assertTrue(0. < profiles["early"] < profiles["uniform"] < profiles["late"] < 1.)
        self.assertTrue(fraction < critical["boundary_weight_fraction"]
                        < critical["boundary_second_moment_fraction"] < 1.)
        with self.assertRaises(ValueError):
            ray_check.check(100, 0)

    def test_r8_is_scored_against_the_original_green_only_source(self):
        from research.tungsten import halo_check as bench

        # The new arm prefers the other source. It must not change the
        # common fit even when its own red and green profiles disagree.
        narrow, wide = (np.exp(-(bench.R / size)**2) for size in (130., 270.))
        target = np.column_stack((wide, narrow))
        red = np.array([narrow, wide])

        def example(disc, model, veil):
            green = [wide, narrow] if model == "r8" else [narrow, wide]
            return np.stack((red, green), axis=-1), [1., 2.], [5., 6.]

        with patch.object(bench, "simulate", side_effect=example):
            args = ([target], True, True, 0.)
            original = bench.compare(*args)
            study = bench.compare(*args, include_r8=True)
        row = study.pop("r8")
        self.assertEqual(study, original)
        self.assertEqual(row["rows"][0]["assumed_peak_ev"], 6.)
        shared = row["common_source_rows"][0]
        self.assertEqual(shared["assumed_peak_ev"], 5.)
        self.assertEqual(shared["assumed_size_um"], 1.)
        self.assertLess(shared["bias_0_100"], 0.)

    def test_r8_known_lamp_and_native_crops(self):
        rng = np.random.default_rng(8)
        rgb = rng.random((121, 1101, 3), dtype="f")
        rgb[17:52, 536:547] *= 32.
        frame = photo.Photo(Path("test.dng"), "0"*64, rgb, {"daylight_gate": True, "profile": "test"}, 0.)
        cfg = negative.Settings(gate_mm=8.)
        _, table, _ = illumination.adapter(8, "T3200")(frame, cfg)
        np.testing.assert_array_equal(table, illumination.adapter(7, "T3200")(frame, cfg)[1])
        engine = identity.projection(8)
        args = identity.rendering(8)
        full = engine.render(rgb, cfg, table=table, **args)
        for x, y in ((0, 0), (563, 19), (1048, 58)):
            detail = engine.crop(rgb, (x, y, 53, 63), cfg, table=table, **args)
            np.testing.assert_allclose(detail, full[y:y+63, x:x+53], atol=3.e-6)

    def test_r8_negative_can_only_replay_with_its_own_transport(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            path = root / "scene.png"
            Image.fromarray(np.random.default_rng(8).integers(0, 256, (46, 227, 3), dtype="uint8")).save(path)
            with patch("sys.argv", ["tungsten", "develop", str(path), str(root / "r8"),
                                    "--revision", "8", "--archive"]):
                main()
            original = root / "r8.json"
            meta = proof.replay(original, root / "copy")
            self.assertEqual(meta["renderer_sha256"], identity.registered(8)["reference_sha256"])
            np.testing.assert_array_equal(tifffile.imread(root / "r8.tif"), tifffile.imread(root / "copy.tif"))
            proof.replay(original, root / "bracket", offset=.5)
            proof.render(path, root / "direct", revision=8, settings=negative.Settings(ev=.5))
            np.testing.assert_array_equal(tifffile.imread(root / "direct.tif"),
                                          tifffile.imread(root / "bracket.tif"))
            with self.assertRaises(ValueError):
                proof.replay(original, root / "other", enlarger="ideal")

    def test_gallery_can_isolate_reflections_at_native_resolution(self):
        from dataclasses import asdict
        from research.tungsten import gallery

        rgb = np.random.default_rng(47).random((93, 987, 3), dtype="f")
        rgb[26:50, 380:393] *= 20.
        frame = photo.Photo(Path("test.dng"), "0"*64, rgb,
                            {"profile": "test", "scene_wb": [.9, 1., 1.2]}, -.75)
        cfg = negative.Settings(gate_mm=8., seed=287)
        meta = dict(input={"gate": "test"}, source_sha256=frame.digest, shape=list(rgb.shape),
                    anchor_ev=frame.anchor, settings=asdict(cfg), scene_wb=frame.info["scene_wb"], timing=.4)
        with patch.object(photo, "load", return_value=frame) as reopen:
            source_frame = gallery.original_source("test.dng", meta)
            reopen.assert_called_once_with("test.dng", edge=0, daylight_gate=True, expected=frame.digest)
            with self.assertRaises(ValueError):
                gallery.original_source("test.dng", {**meta, "anchor_ev": 0.})
        actual = gallery.without_return(source_frame, (330, 23, 119, 53), meta)
        expected = coupled.render(rgb, negative.Settings(gate_mm=8., seed=287, halation=0.),
                                  **identity.rendering(8, meta["scene_wb"], .4))
        np.testing.assert_allclose(actual, expected[23:76, 330:449], atol=3.e-6)
        self.assertEqual(meta["settings"], asdict(cfg))

    def test_measured_sources_have_no_synthetic_brightness(self):
        from research.tungsten import contributors

        # Equal emitters on opposite sides of a dark crop must contribute
        # equally even if only one was flagged as saturated by the sensor.
        rgb = np.zeros((180, 800, 3), dtype="f")
        rgb[84:96, 381:390] = rgb[84:96, 410:419] = 1.
        copy = rgb.copy()
        mask = np.zeros((90, 400), dtype=np.uint8)
        box = (390, 84, 20, 12)
        self.assertFalse(contributors.measure(rgb, mask, box)["bands"])
        for revision in (7, 8):
            mask[42:48, 190:195] = 4
            mask[42:48, 205:210] = 1
            report = contributors.measure(rgb, mask, box, revision, gate_mm=8.)
            self.assertLess(report["relative_to_peak_error"], 2.e-6)
            self.assertEqual(report["near_ceiling"]["some"], 0.)
            shares = report["bands"][0]["shares"]
            for name, expected in (("partial", .5), ("all_four", .5), ("clear", 0.)):
                self.assertAlmostEqual(shares[name], expected, places=6)
        np.testing.assert_array_equal(rgb, copy)
        with self.assertRaises(ValueError):
            contributors.measure(rgb, mask[:, :-1], box)
        with self.assertRaises(ValueError):
            contributors.measure(rgb, mask, (-1, 0, 10, 20))

    @unittest.skipUnless((source.ROOT/"glass.csv").exists(), "Optional Wratten sample")
    def test_filters_act_before_layer_capture(self):
        for code in ("85", "85B"):
            w = exposure.glass(code)
            self.assertTrue(w[650-380] > w[440-380] > 0.)
            result = transport.weights(1., w).reshape(-1, 3, 3).sum(1)
            np.testing.assert_allclose(result, w[:, None]*halation.weights(0.), atol=1.e-12)

    def test_grain_matches_aperture_and_tracks_density(self):
        for pitch in (36000/11664., 36000/6016.):
            aperture_ = aperture.aperture(pitch)
            self.assertAlmostEqual(aperture_.sum(), 1.)
            for ev in (-3., 1.):
                result = measure.flat_field(pitch, ev, side=384, seed=23, texture=clusters.granulate)
                self.assertLess(max(abs(v) for v in result["relative"]), .09)
                self.assertLess(max(abs(v) for v in result["mean_shift"]), .004)
        self.assertTrue((np.diff(clusters.fractions(chem.film().loads)[:, 0], axis=0) >= 0).all())

    def test_clipping_stress_only_amplifies_fully_clipped_blocks(self):
        from research.tungsten import highlights

        rgb = np.full((122, 160, 3), .08, dtype="f")
        rgb[54:62, 76:84] = 2.
        count = np.zeros((61, 80), dtype=np.uint8)
        box = (35, 19, 85, 83)
        params = dict(gate_mm=8., revision=6)
        _, plain, stress, mask, stats = highlights.compare(rgb, count, box, None, **params)
        self.assertEqual(stats, [])
        self.assertFalse(mask.any())
        np.testing.assert_array_equal(stress, plain)
        count[27:31, 38:42] = 3
        _, plain, stress, _, _ = highlights.compare(rgb, count, box, None, **params)
        np.testing.assert_array_equal(stress, plain)
        count[count == 3] = 4
        _, plain, stress, mask, stats = highlights.compare(rgb, count, box, None, **params)
        self.assertEqual(np.count_nonzero(mask), 64)
        self.assertTrue(stats)
        self.assertTrue(all(row["pixels"] >= 128 for row in stats))
        rgb[54:62, 76:84] *= 4.
        cfg = negative.Settings(gate_mm=8., grain=0.)
        direct = transport.render(rgb, cfg, **identity.rendering(6))
        np.testing.assert_allclose(stress, direct[19:102, 35:120], atol=2.e-6)

    def test_no_texture_no_change_and_grain_origins(self):
        a = np.full((71, 85, 3), .4, dtype="f")
        direct = interaction.interact(a.copy())
        np.testing.assert_array_equal(clusters.granulate(a.copy(), 4., 1, 0.), direct)
        full = clusters.granulate(a.copy(), 4., 123, 1.)
        crop = clusters.granulate(a[4:68, 7:42].copy(), 4., 123, 1., (4, 7))
        np.testing.assert_array_equal(full[4:68, 7:42], crop)
        another = clusters.granulate(a.copy(), 4., 124, 1.)
        self.assertFalse(np.array_equal(full, another))

    def test_off_frame_light_and_grain_in_native_windows(self):
        # Short gate gives an actual optical spread at low test resolution.
        bright = np.full((186, 640, 3), .15, dtype="f")
        bright[48:135, 218:225] *= 130.
        cfg = negative.Settings(gate_mm=8., seed=4347)
        params = identity.rendering(6)
        full = transport.render(bright, cfg, **params)
        for x, y in [(0, 0), (235, 51), (560, 100)]:
            expected = full[y:y+71, x:x+80]
            actual = transport.crop(bright, (x, y, 80, 71), cfg, **params)
            np.testing.assert_allclose(actual, expected, atol=3.e-6)
        partial = grain_window.without_grain(transport.expose(bright, 12.5, cfg),
                         {"pitch_um": 12.5, "settings": vars(cfg), "print_reference": params["reference"]},
                         (240, 38, 50, 54))
        dry = transport.render(bright, negative.Settings(gate_mm=8., grain=0.), **params)
        np.testing.assert_allclose(partial, dry[38:92, 240:290], atol=3.e-6)

    def test_r7_optical_crops_match_full_projection(self):
        light = np.full((192, 650, 3), .22, dtype="f")
        light[56:133, 218:224] *= 65.
        cfg = negative.Settings(gate_mm=8.)
        args = identity.rendering(7)
        pitch = 8000. / 650
        field = transport.expose(light, pitch, cfg)
        dye = negative.develop(field, pitch, cfg, texture=identity.texture(6))
        expected = enlargement.print_negative(dye, args["reference"], pitch)
        engine = identity.projection(7)
        np.testing.assert_allclose(engine.render(light, cfg, **args), expected, atol=2.e-7)
        dry = engine.render(light, negative.Settings(gate_mm=8., grain=0.), **args)
        for x, y in ((0, 0), (235, 51), (568, 120)):
            box = (x, y, 82, 72)
            roi = np.s_[y:y+72, x:x+82]
            actual = engine.crop(light, box, cfg, **args)
            np.testing.assert_allclose(actual, expected[roi], atol=3.e-6)
            meta = dict(settings=vars(cfg), pitch_um=pitch, print_reference=args["reference"])
            partial = grain_window.without_grain(field, meta, box, optical=True)
            np.testing.assert_allclose(partial, dry[roi], atol=3.e-6)

    def test_finite_enlarger_preserves_a_uniform_negative(self):
        reference = np.full(3, chem.REFERENCE)
        load = chem.film().develop(reference)
        for pitch in (3.1, 6., 19.):
            for kernel in enlargement.projection(pitch):
                self.assertAlmostEqual(kernel.sum(), 1.)
            patch = np.broadcast_to(load, (20, 32, 3)).astype("f")
            proof_ = enlargement.print_negative(patch, reference, pitch)
            np.testing.assert_allclose(proof_, .18, atol=1.e-6)

    def test_same_developed_r6_r7_negative_and_lens_swap(self):
        with TemporaryDirectory() as temp:
            folder = Path(temp)
            path = folder/"rgb.png"
            Image.fromarray(np.random.default_rng(43).integers(1, 244, (68, 512, 3), dtype="uint8")).save(path)
            cfg = negative.Settings(gate_mm=8.)
            a = proof.render(path, folder/"a", settings=cfg, revision=6, keep=True)
            b = proof.render(path, folder/"b", settings=cfg, revision=7, keep=True)
            for suffix in (".cmy.npy", ".field.npy"):
                self.assertEqual(a["files"][suffix], b["files"][suffix])
            p = proof.replay(folder/"a.json", folder/"enlarged", enlarger="8x")
            q = proof.replay(folder/"b.json", folder/"ideal", enlarger="ideal")
            self.assertEqual((p["version"], q["version"]), (7, 6))
            for direct, replay in (("b", "enlarged"), ("a", "ideal")):
                np.testing.assert_array_equal(tifffile.imread(folder/(direct+".tif")),
                                              tifffile.imread(folder/(replay+".tif")))

    def test_replay_and_manifest_integrity(self):
        with TemporaryDirectory() as tmp:
            folder = Path(tmp)
            image = folder/"test.png"
            array = np.random.default_rng(26).integers(10, 244, (64, 96, 3), dtype="uint8")
            Image.fromarray(array).save(image)
            stem = folder/"original"
            with patch("sys.argv", ["tungsten", "develop", str(image), str(stem), "--archive"]):
                main()
            manifest = stem.with_suffix(".json")
            data = json.loads(manifest.read_text())
            self.assertEqual(data["version"], 6)

            def to_pixels(name):
                return tifffile.imread(folder/(name+".tif"))

            proof.replay(manifest, folder/"print")
            proof.replay(manifest, folder/"rebuild", offset=0.)
            proof.replay(manifest, folder/"open", offset=1.)
            proof.replay(manifest, folder/"fixed", timing=0.)
            expected = to_pixels("original")
            np.testing.assert_array_equal(to_pixels("print"), expected)
            np.testing.assert_array_equal(to_pixels("rebuild"), expected)
            self.assertGreater(to_pixels("open").mean(), expected.mean())
            self.assertFalse(np.array_equal(to_pixels("fixed"), expected))
            with self.assertRaises(FileExistsError):
                proof.replay(manifest, stem)
            with self.assertRaises(ValueError):
                proof.replay(manifest, folder/"wrong", enlarger="8x", offset=1.)
            with self.assertRaises(ValueError):
                proof.replay(folder/"print.json", folder/"again")
            with self.assertRaises(ValueError):
                proof.render(image, folder/"bad_input", adapter=illumination.adapter(6, "T3200"))
            values = stem.with_suffix(".cmy.npy")
            with values.open("ab") as f:
                f.write(b"changed")
            with self.assertRaisesRegex(ValueError, "archive"):
                proof.replay(manifest, folder/"invalid")
            data["settings"]["ev"] = .5
            manifest.write_text(json.dumps(data))
            with self.assertRaisesRegex(ValueError, "manifest"):
                proof.replay(manifest, folder/"altered", offset=1.)

    def test_same_dyes_different_enlargers(self):
        with TemporaryDirectory() as tmp:
            folder = Path(tmp)
            pixels = np.random.default_rng(11).integers(20, 220, (72, 420, 3), dtype="uint8")
            image = folder/"original.png"
            Image.fromarray(pixels).save(image)
            proof.render(image, folder/"base", revision=3, keep=True, settings=negative.Settings(gate_mm=8.))
            meta = proof.replay(folder/"base.json", folder/"optical", enlarger="8x")
            self.assertEqual(meta["version"], 4)
            self.assertEqual(meta["original_manifest_sha256"], photo.sha256(folder/"base.json"))
            self.assertFalse(np.array_equal(tifffile.imread(folder/"base.tif"), tifffile.imread(folder/"optical.tif")))


if __name__ == "__main__":
    unittest.main()
