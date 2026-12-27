"""R11–R17. Independent development, RAW reconstruction and audit invariants."""
import hashlib
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase, skipUnless
from unittest.mock import patch

import numpy as np
import tifffile

from research.e100.host import HOST
from filmcomputer import material, photo, versions
from research.e100 import (emulsion, optics, prepare, r6, r7_history, r10a, r11, r12, r13, r14,
                           r15, r16, r17, reversal, series, series_agreement, series_archive, series_check,
                           series_clear, series_external,
                           series_gallery, series_gamut, series_headroom, series_highlight, series_light,
                           series_maps, series_motion, series_patches, series_photos, series_process, series_profile,
                           series_replay, series_response, series_violet, series_white, spectral as spec, targets)

ROOT = prepare.ROOT
READY = all((ROOT / name).exists() for name in spec.INPUTS) and emulsion.TREND.exists()
K3 = READY and all((sources.ROOT / f"{n}.zip").exists()
                   for sources in (targets, r7_history) for n in sources.HASHES)


class MeasurementTests(TestCase):
    def test_camera_light(self):
        xyz = spec.lamp("D65") @ spec.observer_xyz()
        neutral = xyz + [.016, 0., -.009]
        raw = r10a.daylight(neutral, {"unknown": np.eye(3)})
        trial = r12.daylight(neutral, {"unknown": np.eye(3)})
        self.assertEqual(raw["kelvin"], trial["kelvin"])
        self.assertEqual(raw["xy"], trial["as_shot_xy"])
        mid = .5 * (spec.lamp(float(raw["kelvin"])) + raw["spectrum"])
        np.testing.assert_allclose(trial["spectrum"], mid, rtol=2.e-13)
        self.assertAlmostEqual(float(mid @ spec.observer_xyz()[:, 1]), 1.)

    def test_no_light_or_missing_tail(self):
        data = np.zeros((3, 401))
        data[1, 3] = -1.
        data[2, 7] = np.nan
        counts = series_light.illumination(data)
        self.assertEqual(counts["invalid"], 3)
        self.assertEqual(counts["accepted"], 0)
        with self.assertRaises(ValueError):
            series_light.illumination(data, start=420)
        with self.assertRaises(ValueError):
            series_light.illumination(data[:, 1:], start=381)
        spd = spec.lamp("D65")[40:][None, :]
        result = series_light.illumination(spd, start=420, weights=np.ones((401, 3)))
        self.assertEqual(result["band_nm"], [420, 780])
        self.assertEqual(result["accepted"], 1)

    def test_sampling_and_white_diagnostic(self):
        y, x = series_maps.sample_grid(256, 512)
        self.assertEqual((y.size, x.size), (64, 128))
        self.assertTrue((y+y[::-1] == 255).all())
        sensor = np.ones((401, 3))
        factors = series_white.factors(np.array([.25, 1., 4.]), sensor, spec.lamp("D55"))
        np.testing.assert_allclose(factors[1]**2, factors[2])
        np.testing.assert_allclose(factors[:, 1], 1.)
        np.testing.assert_allclose(factors[0], 1.)

    def test_spectral_white_is_only_a_diagnostic(self):
        patch = np.linspace(.4, .8, 41)
        ladder = np.stack((patch, .7*patch, .1*patch))
        relative = series_clear.color(ladder, True)
        np.testing.assert_allclose(relative[0], [100, 0, 0], atol=1.e-9)
        self.assertGreater(abs(series_clear.color(ladder, False)[0, 2]), 1.)
        np.testing.assert_allclose(series_clear.match(relative[::-1], np.array([[110, 0., 0.]])),
                                   relative[:1], atol=1.e-9)
        with self.assertRaises(ValueError):
            series_clear.color(np.zeros((1, 41)), False)

    def test_malformed_inputs(self):
        with TemporaryDirectory() as tmp:
            p = Path(tmp)
            for name in ("q60.zip", "z119-15.pdf"):
                (p/name).write_bytes(b"Wrong measurement source")
            with self.assertRaisesRegex(ValueError, "Unexpected"):
                series_external.legacy(p, "E3")
            with self.assertRaisesRegex(ValueError, "pinned"):
                series_process.read(p/"z119-15.pdf")
            (p/"different").write_bytes(b"earlier proof")
            with self.assertRaisesRegex(ValueError, "Different existing"):
                series_gallery.copy(p/"q60.zip", p/"different")
        with self.assertRaises(ValueError):
            series_photos.change(np.zeros((2, 3)), np.zeros((3, 3)))
        with self.assertRaises(ValueError):
            series.crops({"sky": {"q1": (1.1, .02)}}, "q1", 4000, 3000)
        self.assertEqual(series.crops({"sky": {"q1": (0., 1.)}}, "q1", 6016, 4016)["sky"],
                         [0, 3504, 512, 512])

    def test_missing_ink(self):
        image = np.zeros((8, 4, 3), dtype=np.uint8)
        image[1, 0, 0] = 130
        image[2, 0, 0] = 130
        image[6, 3, 2] = 240
        points = series_motion.lines(image, 75)
        self.assertEqual(points[0, 0], 1.5)
        self.assertEqual(points[3, 2], 6.)
        self.assertEqual(np.isfinite(points).sum(), 2)

    def test_reference_labels_and_swatches(self):
        labels = [f"{c}{j}" for c in "ABCDEFGHIJKL" for j in range(1, 23)]
        labels.extend(f"GS{j}" for j in range(24))
        order = np.random.default_rng(607).permutation(288)
        ids = np.array(labels)[order]
        lab = np.column_stack((np.arange(288)/3., np.zeros((288, 2))))
        np.testing.assert_array_equal(ids[series_patches.indices(ids)], labels)
        self.assertEqual(series_archive.fingerprint(ids, lab[order]),
                         series_archive.fingerprint(np.array(labels), lab))
        self.assertNotEqual(series_archive.fingerprint(ids, lab), series_archive.fingerprint(ids, lab+1.e-7))
        invalid = ids.copy()
        invalid[0] = invalid[-1]
        for bad in (invalid, ids[:-1], np.append(ids, ids[0])):
            with self.assertRaises(ValueError):
                series_patches.indices(bad)
        colors = series_patches.swatches(np.array([[0., 0., 0.], [100., 0., 0.], [50., 155., -155.]]))
        self.assertEqual([s[:7] for s in colors[:2]], ["#000000", "#ffffff"])
        self.assertTrue(colors[-1].endswith("*"))
        with TemporaryDirectory() as temp:
            path = Path(temp)
            with self.assertRaisesRegex(ValueError, "Unknown K3"):
                series_archive.archive("../bad", path)
            key = next(iter(series_archive.HASHES))
            (path/(key+".zip")).write_bytes(b"other")
            with self.assertRaisesRegex(ValueError, "Unexpected archive"):
                series_archive.archive(key, path)

    def test_violet_prediction_excludes_the_unseen_bands(self):
        nm = spec.NM
        filters = np.exp(-.5*((nm[None, :] - np.array([620., 540., 455.])[:, None])/38.)**2)
        fixed = series_violet.attenuation(nm, [1.2, 406., 11.])
        self.assertTrue((np.diff(fixed) <= 0.).all())
        slide = optics.Slide(np.arange(2.), np.ones((2, 3)), filters, fixed)
        truth = slide.transmittance(np.array([[.14, .33, .97], [.2, .8, 1.1]]))[:, ::10]
        masked = truth.copy()
        hidden = (targets.WAVE < 450) | (targets.WAVE > 690)
        masked[:, hidden] = np.nan
        np.testing.assert_allclose(series_violet.infer_visible(masked, slide), truth, atol=2.e-14)
        unit = series_agreement.neutral_unit(slide, "D50")
        observer = spec.lamp("D50")[:, None]*spec.observer_xyz()
        np.testing.assert_allclose(slide.transmittance(unit) @ observer, observer.sum(0)*.1, atol=2.e-12)

    def test_light_normalization(self):
        basis = np.linspace(.3, 1., 401)[:, None] * np.array([.5, 1., 2.])
        normalized = series_agreement.relative_weights(basis)
        np.testing.assert_allclose(spec.lamp("D55") @ normalized, 1., atol=1.e-12)
        np.testing.assert_allclose(normalized, series_agreement.relative_weights(basis * [6., .3, 4.]))
        for invalid in (np.zeros((401, 3)), basis[1:], -basis, basis+np.nan):
            with self.assertRaises(ValueError):
                series_agreement.relative_weights(invalid)

    def test_v2_curve_before_profile_comparison(self):
        data = np.random.default_rng(100).uniform(0., 1., size=(130, 71, 3)).astype(np.float32)
        data[0, 0] = 0.
        data[0, 1] = 1.
        before = data.copy()
        out, gain = series_profile.apply(data, (4., .125))
        self.assertEqual(gain[0, 0], 1.)
        self.assertAlmostEqual(float(gain[0, 1]), 1.+4./1.125, places=6)
        np.testing.assert_array_equal(data, before)
        np.testing.assert_array_equal(data*gain[..., None], out)
        self.assertTrue((gain >= 1.).all() and (gain <= 5.).all())
        for params in ((-1., .05), (1., 0.), (np.nan, .1)):
            with self.assertRaises(ValueError):
                series_profile.apply(data, params)
        data[-1, -1, 0] = np.inf
        with self.assertRaises(ValueError):
            series_profile.apply(data, (4., .125))

    def test_second_release_is_checked_on_both_modes(self):
        with TemporaryDirectory() as temp:
            old, new = [Path(temp)/k for k in ("old", "new")]
            for folder, commit in ((old, "b"*40), (new, "c"*40)):
                for mode in ("main-check", "camera"):
                    (folder/mode).mkdir(parents=True)
                    for k in ("x2d", "q1"):
                        stem = folder/mode/f"{k}-fc"
                        image = stem.with_suffix(".tif")
                        tifffile.imwrite(image, np.zeros((129, 8, 3), dtype=np.uint16), photometric="rgb")
                        record = dict(camera=k, commit=commit, metered=mode == "main-check", width=8, height=129,
                                      anchor_ev=0., controls=series_gallery.RELEASE, renderer_sha256="a"*64,
                                      source_sha256="e"*64, files={".tif": photo.sha256(image)})
                        stem.with_suffix(".json").write_text(json.dumps(record))
            counts = series_replay.verify_release(new, old, "c"*40)["channel_samples"]
            self.assertEqual(sum(counts.values()), 4*129*8*3)
            with self.assertRaisesRegex(ValueError, "Mismatched controls"):
                series_replay.verify_release(new, old, "f"*40)
            dest = tifffile.memmap(image)
            dest[-1, -1, 2] = 1
            dest.flush()
            with self.assertRaisesRegex(ValueError, "Changed release file"):
                series_replay.verify_release(new, old, "c"*40)
            record["files"][".tif"] = photo.sha256(image)
            stem.with_suffix(".json").write_text(json.dumps(record))
            with self.assertRaisesRegex(ValueError, "Changed release pixels"):
                series_replay.verify_release(new, old, "c"*40)


@skipUnless(READY, "Prepare the independent E100 tables")
class FrozenModels(TestCase):
    def test_registered_and_isolated(self):
        rgb = np.full((19, 27, 3), .18, np.float32)
        with (patch.object(material, "_profile", side_effect=AssertionError("installed profile")),
              patch.object(material, "_process", side_effect=AssertionError("installed process")),
              patch.object(optics, "slide", side_effect=AssertionError("R5 optics")),
              patch.object(targets, "verified", side_effect=AssertionError("K3"))):
            for key, model in series.MODELS.items():
                with self.subTest(key=key):
                    info = model.identity()
                    rec, = [r for r in versions.history()["reversal"] if r["revision"] == info["revision"]]
                    self.assertEqual(rec["status"], "research_only")
                    self.assertEqual(HOST[rec["reference_sha256"]], info["renderer_sha256"])
                    self.assertEqual(rec["profiles"], info["profiles"])
                    self.assertFalse(any(name.endswith(".zip") for name in info["profiles"]))
                    self.assertEqual(info["revision"], "ektachrome100-independent-"+key)
                    for view in ("lightbox", "lab_scan"):
                        output = model.render(rgb, view=view)
                        self.assertEqual(rgb.shape, output.shape)
                        self.assertTrue(np.isfinite(output).all())
                    with self.assertRaises(ValueError):
                        model.render(rgb, camera="x2d")

    def test_fixed_endpoints_and_matched_neutrals(self):
        log_h, gains = r11.registration()
        self.assertAlmostEqual(np.prod(gains), 1., places=9)
        np.testing.assert_allclose(r11.direct_neutral(10.**log_h), 1., atol=2.e-8)
        h = np.geomspace(1.e-4, 10., 1501)[:, None]*np.ones(3)
        ideal = r11.neutral_curve().develop(h)
        self.assertLess(np.max(np.diff(ideal, axis=0)), 1.e-8)
        np.testing.assert_allclose(ideal[[0, -1]], r6.slide().amounts[[0, -1]], atol=2.e-8)
        for m in series.MODELS.values():
            limit = 10.**r6.slide().log_h[-1] if m is r17 else np.inf
            use = h[:, 0] <= limit
            np.testing.assert_allclose(m.develop(h[use]), ideal[use], rtol=0, atol=1.e-11)

    def test_power_extension_and_stability(self):
        slide = r6.slide()
        end = 10.**slide.log_h[-1]
        f, predict = r17.fit()
        self.assertTrue(0. < f[0] < 1.)
        self.assertFalse(f.flags.writeable)
        np.testing.assert_allclose(predict(end), slide.amounts[-1])
        levels = np.geomspace(end, 4.*end, 201)[:, None]*np.ones(3)
        a = r17.develop(levels)
        self.assertTrue(np.all(np.diff(a[:101], axis=0) < 0.))
        np.testing.assert_allclose(a[100:], np.broadcast_to(predict(2.*end), a[100:].shape))
        self.assertTrue((r17.limits()[0] < a[-1]).all())
        self.assertTrue((np.diff(r17.grid()) > 0.).all())
        for bad in (0., -1., np.nan):
            with self.assertRaises(ValueError):
                r17.continuation(np.full(10, bad), slide.amounts[:10])
        with self.assertRaises(ValueError):
            r17.continuation(10.**slide.log_h, slide.amounts, law="missing")
        terms = series_highlight.forecasts()
        self.assertLess(terms["power"]["worst_rms_d"], .0076)
        self.assertGreater(terms["hold"]["worst_rms_d"], .08)
        data = series_check.chemistry(n=144, models=(("r17", r17),),
                                      domain=r17.grid()[[0, -1]], reference=r17.neutral_curve())["r17"]
        for metric in ("ag_error", "iodide_error", "maximum_neutral_difference"):
            self.assertLess(data[metric], 1.e-10)
        self.assertLess(data["lut_delta_e00"]["max"], .05)

    def test_conditioned_inversion(self):
        doses = np.array([[.05, .23, .1], [1.71, .45, .21], [.21, 1.28, 1.9], [.93, 1.93, .1]])
        status = r6.slide().measure(r17.develop(doses))
        h, failed = series_gamut.recover(status, r17.neutral_curve(), r17.develop)
        self.assertEqual(failed, 0)
        np.testing.assert_allclose(r6.slide().measure(r17.develop(10.**h)), status, atol=1.e-7)
        self.assertGreater(h.max(), r6.slide().log_h[-1])

    def test_headroom_counts(self):
        rgb = np.full((17, 31, 3), .18, np.float32)
        xyz = spec.lamp("D55") @ spec.observer_xyz()
        light = r17.daylight(xyz, {"unknown": np.eye(3)})
        result = series_headroom.coverage(rgb, "q1", light, gate_mm=.18, offsets=(-4., 0., 9.))
        self.assertEqual(result["pixels"], 17*31)
        self.assertEqual(result["bracket"][0]["beyond"], 0)
        self.assertEqual(result["bracket"][-1]["beyond_one_stop"], 17*31)

    def test_layer_inventories_and_process_extension(self):
        rates = np.array([[0., .8, 12.], [.11, .2, .3], [.4, .4, .4]])
        for g, sat in ((1., 0.), (r15.gain(), 0.), (r16.gain(), 1.)):
            z = r16.process(rates, g, saturation=sat)
            np.testing.assert_allclose(z.first_silver + z.color_silver,
                                       np.broadcast_to(reversal.AG, z.remaining.shape), atol=1.e-14)
            self.assertTrue((z.mobile >= 0).all())
            self.assertTrue((z.escaped >= 0).all())
            np.testing.assert_allclose(z.escaped+z.mobile.sum(-1),
                                       (z.first_silver*reversal.IODIDE).sum(-1), atol=1.e-14)
            np.testing.assert_allclose(series_process.response(rates, g, sat), z.amounts, atol=1.e-13)
            if g == 1.:
                np.testing.assert_allclose(reversal.process(rates, reversal.inhibition()).amounts, z.amounts)
            if sat == 0.:
                np.testing.assert_allclose(r15.process(rates, g).amounts, z.amounts)
        for g, rate, sat in ((-1., rates, 1.), (1., -rates, 1.), (1., rates, -1.)):
            with self.assertRaises(ValueError):
                r16.process(rate, g, saturation=sat)

    def test_sensitivity_after_normalization(self):
        d55 = spec.lamp("D55")
        for m in (r14, r15, r16, r17):
            weights = m.film_weights()
            self.assertFalse(weights.flags.writeable)
            np.testing.assert_allclose(d55 @ weights, 1., atol=1.e-12)
            score = series_response.monochrome(m.develop, weights)
            self.assertEqual(score["n"], 77)
            goal = {r14: .318, r15: .107, r16: .107, r17: .116}
            self.assertAlmostEqual(score["rms_ev"], goal[m], delta=.002)
        s = spec.table(spec.charts.PATH.name)[:, 3]
        self.assertAlmostEqual(r16.single_blue(.683/(d55@s), r16.gain()), 1., places=8)
        with self.assertRaises(ValueError):
            r14.inverse_thresholds(r11.develop, np.zeros((10, 3)), np.ones(3))

    def test_table_vs_direct(self):
        for row in series_check.chemistry(n=256).values():
            self.assertLess(row["maximum_neutral_difference"], 1.e-10)
            self.assertLess(row["lut_delta_e00"]["max"], .05)
            self.assertLess(row["finer_delta_e00"]["max"], .1)

    def test_camera_neutral_and_native_crop(self):
        rng = np.random.default_rng(516)
        rgb = rng.uniform(.05, .6, size=(111, 171, 3)).astype("f")
        xyz = spec.lamp("D55") @ spec.observer_xyz()
        light = r12.daylight(xyz, {"unknown": np.eye(3)})
        for key, width in (("q1", 6016), ("x2d", 11664)):
            for m in (r13, r14, r16, r17):
                pred = m.predictor(key, light)
                self.assertTrue(0. < pred.gain <= 1.)
                self.assertTrue(np.all((pred.confidence >= 0) & (pred.confidence <= 1)))
                np.testing.assert_allclose(pred.correction(np.zeros((1, 2))), 0., atol=1.e-8)
            cfg = dict(camera=key, light=light, full_width=width, gate_mm=36.)
            for m in (r16, r17):
                full = m.render(rgb, **cfg)
                pad = m.margin(width, 36.)
                y, x = 42, 60
                i, j = max(0, y-pad), max(0, x-pad)
                tile = m.render(rgb[i:y+19+pad, j:x+29+pad], origin=(i, j), **cfg)
                np.testing.assert_allclose(full[y:y+19, x:x+29], tile[y-i:y-i+19, x-j:x-j+29], atol=3.e-6)
                self.assertEqual(series.output_digest(full), series.output_digest(full.copy(order="F")))
                with TemporaryDirectory() as tmp:
                    p = Path(tmp)/"detail.tif"
                    photo.write_image(p, full)
                    self.assertEqual(series.output_digest(full), hashlib.sha256(tifffile.imread(p)).hexdigest())

    def test_unchanged_grain_strength(self):
        for width in (11664, 6016):
            measurement = series_check.grain(width, edge=384, seeds=(11, 41))
            self.assertAlmostEqual(measurement["rms_1000"], 8., delta=.4)
            self.assertAlmostEqual(measurement["density"], 1., delta=.002)

    @skipUnless(K3, "Prepare K3 and its historical cohorts")
    def test_clear_misses_retained(self):
        audit = series_clear.audit()
        for k, files in (("recent", 6), ("historic", 10)):
            group = audit[k]
            row = group["r11_r16"]
            self.assertEqual(row["outside"], files)
            self.assertEqual(row["all"]["steps"], files*24)
            self.assertEqual(row["relative"]["all"]["steps"], files*23)
            self.assertGreater(row["relative"]["all"]["median"], group["r8_r10a"]["relative"]["all"]["median"])
            self.assertLess(row["absolute"]["bright"]["median"], group["r8_r10a"]["absolute"]["bright"]["median"])
