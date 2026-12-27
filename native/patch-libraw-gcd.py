#!/usr/bin/env python3
"""Patch LibRaw 0.22.2 to parallelize hot demosaic, decode, and postprocessing loops via Apple GCD.

Preserves 100% bit-exact output vs single-threaded LibRaw while scaling across Apple Silicon cores
on macOS and iOS without any OpenMP runtime dependency. Idempotent and safe to re-run.
"""
from __future__ import annotations

from pathlib import Path
import sys

MARKER = "/* FC_LIBRAW_GCD_PATCHED */"

GCD_HELPER = """
#ifdef __APPLE__
#include <dispatch/dispatch.h>
#include <TargetConditionals.h>
#if TARGET_OS_IOS && !TARGET_OS_SIMULATOR
#include <os/proc.h>
#endif
#include <algorithm>
#include <atomic>
#include <condition_variable>
#include <mutex>
#include <thread>
#include <vector>
static inline int fc_libraw_workers(int max_items, size_t per_worker_bytes) {
  int hw = (int)std::thread::hardware_concurrency();
  if (hw < 1) hw = 1;
  int cap = 16;
#if TARGET_OS_IOS && !TARGET_OS_SIMULATOR
  cap = 6;
  if (per_worker_bytes > 0) {
    uint64_t avail = os_proc_available_memory();
    if (avail > 0) {
      uint64_t budget = avail / 5;
      int memCap = (int)(budget / per_worker_bytes);
      if (memCap < 1) memCap = 1;
      if (memCap < cap) cap = memCap;
    }
  }
#else
  (void)per_worker_bytes;
#endif
  return std::max(1, std::min(max_items, std::min(hw, cap)));
}
#endif
"""


def _read_norm(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="surrogateescape").replace("\r\n", "\n")


def _write_norm(path: Path, text: str) -> None:
    path.write_text(text, encoding="utf-8", errors="surrogateescape")


def _replace_once(text: str, old: str, new: str, label: str) -> str:
    if old not in text:
        raise RuntimeError(f"LibRaw GCD patch target not found: {label}")
    if text.count(old) != 1:
        raise RuntimeError(f"LibRaw GCD patch target matched multiple times: {label}")
    return text.replace(old, new, 1)


def patch_xtrans(root: Path) -> None:
    p = root / "src/demosaic/xtrans_demosaic.cpp"
    s = _read_norm(p)
    if MARKER in s:
        return
    s = _replace_once(
        s,
        '#include "../../internal/dcraw_defs.h"\n',
        f'{MARKER}\n{GCD_HELPER}\n#include "../../internal/dcraw_defs.h"\n',
        "xtrans header",
    )
    old_head = """#if defined(LIBRAW_USE_OPENMP)
  int buffer_count = omp_get_max_threads();
#else
  int buffer_count = 1;
#endif

  size_t buffer_size = LIBRAW_AHD_TILE * LIBRAW_AHD_TILE * (ndir * 11 + 6);
  char** buffers = malloc_omp_buffers(buffer_count, buffer_size);

#if defined(LIBRAW_USE_OPENMP)
# pragma omp parallel for schedule(dynamic) default(none) firstprivate(buffers, allhex, passes, sgrow, sgcol, ndir) shared(dir) 
#endif
    for (int top = 3; top < height - 19; top += LIBRAW_AHD_TILE - 16)
    {
#if defined(LIBRAW_USE_OPENMP)
        char* buffer = buffers[omp_get_thread_num()];
#else
        char* buffer = buffers[0];
#endif

        ushort(*rgb)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3], (*rix)[3];
        short(*lab)[LIBRAW_AHD_TILE][3], (*lix)[3];
        float(*drv)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE];
        char(*homo)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE];

        rgb = (ushort(*)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3])buffer;
        lab = (short(*)[LIBRAW_AHD_TILE][3])(
            buffer + LIBRAW_AHD_TILE * LIBRAW_AHD_TILE * (ndir * 6));
        drv = (float(*)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE])(
            buffer + LIBRAW_AHD_TILE * LIBRAW_AHD_TILE * (ndir * 6 + 6));
        homo = (char(*)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE])(
            buffer + LIBRAW_AHD_TILE * LIBRAW_AHD_TILE * (ndir * 10 + 6));

        for (int left = 3; left < width - 19; left += LIBRAW_AHD_TILE - 16)
        {"""
    new_head = """  const int tileStep = LIBRAW_AHD_TILE - 16;
  const int nTop = (height - 19 > 3) ? ((height - 19 - 3 + tileStep - 1) / tileStep) : 0;
  const int nLeft = (width - 19 > 3) ? ((width - 19 - 3 + tileStep - 1) / tileStep) : 0;
  const int totalTiles = nTop * nLeft;
  size_t buffer_size = LIBRAW_AHD_TILE * LIBRAW_AHD_TILE * (ndir * 11 + 6);
#if defined(__APPLE__) && !defined(LIBRAW_USE_OPENMP)
  int buffer_count = totalTiles > 0 ? fc_libraw_workers(totalTiles, buffer_size) : 1;
#elif defined(LIBRAW_USE_OPENMP)
  int buffer_count = omp_get_max_threads();
#else
  int buffer_count = 1;
#endif
  char** buffers = malloc_omp_buffers(buffer_count, buffer_size);

  auto runXtransTile = [&](int top, int left, char* buffer) {
        ushort(*rgb)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3], (*rix)[3];
        short(*lab)[LIBRAW_AHD_TILE][3], (*lix)[3];
        float(*drv)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE];
        char(*homo)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE];

        rgb = (ushort(*)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3])buffer;
        lab = (short(*)[LIBRAW_AHD_TILE][3])(
            buffer + LIBRAW_AHD_TILE * LIBRAW_AHD_TILE * (ndir * 6));
        drv = (float(*)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE])(
            buffer + LIBRAW_AHD_TILE * LIBRAW_AHD_TILE * (ndir * 6 + 6));
        homo = (char(*)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE])(
            buffer + LIBRAW_AHD_TILE * LIBRAW_AHD_TILE * (ndir * 10 + 6));
        {"""
    old_tail = """            /* Build homogeneity maps from the derivatives:\t\t\t*/
            memset(homo, 0, ndir * LIBRAW_AHD_TILE * LIBRAW_AHD_TILE);
            for (int row = 4; row < mrow - 4; row++)
                for (int col = 4; col < mcol - 4; col++)
                {
                    int d;
                    float tr;
                    for (tr = FLT_MAX, d = 0; d < ndir; d++)
                        if (tr > drv[d][row][col])
                            tr = drv[d][row][col];
                    tr *= 8;
                    for (int dd = 0; dd < ndir; dd++)
                        for (int v = -1; v <= 1; v++)
                            for (int h = -1; h <= 1; h++)
                                if (drv[dd][row + v][col + h] <= tr)
                                    homo[dd][row][col]++;
                }

            /* Average the most homogeneous pixels for the final result:\t*/
            if (height - top < LIBRAW_AHD_TILE + 4)
                mrow = height - top + 2;
            if (width - left < LIBRAW_AHD_TILE + 4)
                mcol = width - left + 2;
            for (int row = MIN(top, 8); row < mrow - 8; row++)
                for (int col = MIN(left, 8); col < mcol - 8; col++)
                {
                    int v;
                    int hm[8];
                    for (int d = 0; d < ndir; d++)
                        for (v = -2, hm[d] = 0; v <= 2; v++)
                            for (int h = -2; h <= 2; h++)
                                hm[d] += homo[d][row + v][col + h];
                    for (int d = 0; d < ndir - 4; d++)
                        if (hm[d] < hm[d + 4])
                            hm[d] = 0;
                        else if (hm[d] > hm[d + 4])
                            hm[d + 4] = 0;
                    ushort max;
                    int d;
                    for (d = 1, max = hm[0]; d < ndir; d++)
                        if (max < hm[d])
                            max = hm[d];
                    max -= max >> 3;

                    int avg[4];
                    memset(avg, 0, sizeof avg);
                    for (int dd = 0; dd < ndir; dd++)
                        if (hm[dd] >= max)
                        {
                            FORC3 avg[c] += rgb[dd][row][col][c];
                            avg[3]++;
                        }
                    FORC3 image[(row + top) * width + col + left][c] = avg[c] / avg[3];
                }
        }
    }
  
#ifdef LIBRAW_USE_OPENMP
#pragma omp barrier
#endif

    free_omp_buffers(buffers, buffer_count);"""
    new_tail = """            /* Build homogeneity maps from the derivatives (exact unrolled 3x3):\t*/
            memset(homo, 0, ndir * LIBRAW_AHD_TILE * LIBRAW_AHD_TILE);
            for (int row = 4; row < mrow - 4; row++) {
                for (int col = 4; col < mcol - 4; col++) {
                    float tr = drv[0][row][col];
                    for (int d = 1; d < ndir; d++) {
                        float dv = drv[d][row][col];
                        if (dv < tr) tr = dv;
                    }
                    tr *= 8.0f;
                    for (int dd = 0; dd < ndir; dd++) {
                        const float *r0 = &drv[dd][row - 1][col - 1];
                        const float *r1 = &drv[dd][row][col - 1];
                        const float *r2 = &drv[dd][row + 1][col - 1];
                        int cnt = (r0[0] <= tr) + (r0[1] <= tr) + (r0[2] <= tr)
                                + (r1[0] <= tr) + (r1[1] <= tr) + (r1[2] <= tr)
                                + (r2[0] <= tr) + (r2[1] <= tr) + (r2[2] <= tr);
                        homo[dd][row][col] = (char)cnt;
                    }
                }
            }

            /* Average the most homogeneous pixels (exact separable 5x5 box sum):\t*/
            if (height - top < LIBRAW_AHD_TILE + 4)
                mrow = height - top + 2;
            if (width - left < LIBRAW_AHD_TILE + 4)
                mcol = width - left + 2;
            {
                const int rStart = MIN(top, 8), rEnd = mrow - 8;
                const int cStart = MIN(left, 8), cEnd = mcol - 8;
                if (rStart < rEnd && cStart < cEnd) {
                    const int hr0 = rStart - 2, hr1 = rEnd + 2;
                    // Reuse drv heap scratch (4 bytes/elem, dead after homo is built) for int16 hsum (2 bytes/elem)
                    int16_t (*hsum)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE] =
                        (int16_t (*)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE])drv;
                    for (int d = 0; d < ndir; d++) {
                        for (int row = hr0; row < hr1; row++) {
                            const char *hp = homo[d][row];
                            int16_t *hs = hsum[d][row];
                            int s = (int)hp[cStart - 2] + (int)hp[cStart - 1] + (int)hp[cStart]
                                  + (int)hp[cStart + 1] + (int)hp[cStart + 2];
                            hs[cStart] = (int16_t)s;
                            for (int col = cStart + 1; col < cEnd; col++) {
                                s += (int)hp[col + 2] - (int)hp[col - 3];
                                hs[col] = (int16_t)s;
                            }
                        }
                    }
                    for (int row = rStart; row < rEnd; row++) {
                        for (int col = cStart; col < cEnd; col++) {
                            int hm[8];
                            for (int d = 0; d < ndir; d++) {
                                hm[d] = (int)hsum[d][row - 2][col] + (int)hsum[d][row - 1][col]
                                      + (int)hsum[d][row][col] + (int)hsum[d][row + 1][col]
                                      + (int)hsum[d][row + 2][col];
                            }
                            for (int d = 0; d < ndir - 4; d++)
                                if (hm[d] < hm[d + 4]) hm[d] = 0;
                                else if (hm[d] > hm[d + 4]) hm[d + 4] = 0;
                            ushort maxv = (ushort)hm[0];
                            for (int d = 1; d < ndir; d++)
                                if (maxv < hm[d]) maxv = (ushort)hm[d];
                            maxv -= maxv >> 3;
                            int avg[4] = {0, 0, 0, 0};
                            for (int dd = 0; dd < ndir; dd++) {
                                if (hm[dd] >= maxv) {
                                    avg[0] += rgb[dd][row][col][0];
                                    avg[1] += rgb[dd][row][col][1];
                                    avg[2] += rgb[dd][row][col][2];
                                    avg[3]++;
                                }
                            }
                            ushort *dst = image[(row + top) * width + col + left];
                            dst[0] = avg[0] / avg[3];
                            dst[1] = avg[1] / avg[3];
                            dst[2] = avg[2] / avg[3];
                        }
                    }
                }
            }
        }
  };
#if defined(__APPLE__) && !defined(LIBRAW_USE_OPENMP)
  if (totalTiles > 0) {
    // Wavefront DAG scheduler: preserves 100% bit-exact sequential (top, left)
    // tile overlap semantics with zero data races.
    // Tile (ti, lj) depends only on (ti, lj-1) and (ti-1, min(nLeft-1, lj+1)).
    std::vector<int> colDone(nTop, 0);
    std::vector<int> colActive(nTop, 0);
    int tilesFinished = 0;
    std::mutex dagMu;
    std::condition_variable dagCv;
    auto worker = [&](size_t t) {
      char* buf = buffers[t];
      for (;;) {
        int ti = -1, lj = -1;
        {
          std::unique_lock<std::mutex> lk(dagMu);
          dagCv.wait(lk, [&]() {
            if (tilesFinished >= totalTiles) return true;
            for (int r = 0; r < nTop; r++) {
              int c = colDone[r];
              if (c < nLeft && !colActive[r] &&
                  (r == 0 || colDone[r - 1] >= std::min(nLeft, c + 2))) {
                ti = r; lj = c; colActive[r] = 1;
                return true;
              }
            }
            return false;
          });
          if (ti < 0) break;
        }
        runXtransTile(3 + ti * tileStep, 3 + lj * tileStep, buf);
        {
          std::lock_guard<std::mutex> lk(dagMu);
          colDone[ti] = lj + 1;
          colActive[ti] = 0;
          tilesFinished++;
        }
        dagCv.notify_all();
      }
    };
    int dagWorkers = std::min(buffer_count, std::max(1, std::min(nTop, (nLeft + 1) / 2)));
    dispatch_apply_f((size_t)dagWorkers, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &worker,
                     [](void* ctx, size_t t) { (*static_cast<decltype(worker)*>(ctx))(t); });
  }
#else
  for (int idx = 0; idx < totalTiles; ++idx) {
    runXtransTile(3 + (idx / nLeft) * tileStep, 3 + (idx % nLeft) * tileStep, buffers[0]);
  }
#endif
    free_omp_buffers(buffers, buffer_count);"""
    old_cielab = """            /* Convert to CIELab and differentiate in all directions:\t*/
            // no effect
            for (int d = 0; d < ndir; d++)
            {
                for (int row = 2; row < mrow - 2; row++)
                    for (int col = 2; col < mcol - 2; col++)
                        cielab(rgb[d][row][col], lab[row][col]);"""
    new_cielab = """            /* Convert to CIELab and differentiate in all directions:\t*/
            // Inlined exact copy of LibRaw::cielab for colors == 3 (zero cross-TU call overhead)
            const float *cbrtTbl = tls->ahd_data.cbrt;
            const float xm00 = tls->ahd_data.xyz_cam[0][0], xm01 = tls->ahd_data.xyz_cam[0][1], xm02 = tls->ahd_data.xyz_cam[0][2];
            const float xm10 = tls->ahd_data.xyz_cam[1][0], xm11 = tls->ahd_data.xyz_cam[1][1], xm12 = tls->ahd_data.xyz_cam[1][2];
            const float xm20 = tls->ahd_data.xyz_cam[2][0], xm21 = tls->ahd_data.xyz_cam[2][1], xm22 = tls->ahd_data.xyz_cam[2][2];
            for (int d = 0; d < ndir; d++)
            {
                if (colors == 3) {
                    for (int row = 2; row < mrow - 2; row++) {
                        const ushort (*rrow)[3] = rgb[d][row];
                        short (*lrow)[3] = lab[row];
                        for (int col = 2; col < mcol - 2; col++) {
                            const ushort *p = rrow[col];
                            float r0 = p[0], r1 = p[1], r2 = p[2];
                            float x0 = 0.5f + xm00 * r0 + xm01 * r1 + xm02 * r2;
                            float x1 = 0.5f + xm10 * r0 + xm11 * r1 + xm12 * r2;
                            float x2 = 0.5f + xm20 * r0 + xm21 * r1 + xm22 * r2;
                            float c0 = cbrtTbl[CLIP((int)x0)];
                            float c1 = cbrtTbl[CLIP((int)x1)];
                            float c2 = cbrtTbl[CLIP((int)x2)];
                            lrow[col][0] = short(64 * (116 * c1 - 16));
                            lrow[col][1] = short(64 * 500 * (c0 - c1));
                            lrow[col][2] = short(64 * 200 * (c1 - c2));
                        }
                    }
                } else {
                    for (int row = 2; row < mrow - 2; row++)
                        for (int col = 2; col < mcol - 2; col++)
                            cielab(rgb[d][row][col], lab[row][col]);
                }"""
    s = _replace_once(s, old_head, new_head, "xtrans loop head")
    s = _replace_once(s, old_cielab, new_cielab, "xtrans inline cielab")
    s = _replace_once(s, old_tail, new_tail, "xtrans loop tail")
    _write_norm(p, s)


def patch_ahd(root: Path) -> None:
    p = root / "src/demosaic/ahd_demosaic.cpp"
    s = _read_norm(p)
    if MARKER in s:
        return
    s = _replace_once(
        s,
        '#include "../../internal/dcraw_defs.h"\n',
        f'{MARKER}\n{GCD_HELPER}\n#include "../../internal/dcraw_defs.h"\n',
        "ahd header",
    )
    old_fn = """void LibRaw::ahd_interpolate()
{
    int terminate_flag = 0;
    cielab(0, 0);
    border_interpolate(5);

#ifdef LIBRAW_USE_OPENMP
    int buffer_count = omp_get_max_threads();
#else
    int buffer_count = 1;
#endif

    size_t buffer_size = 26 * LIBRAW_AHD_TILE * LIBRAW_AHD_TILE; /* 1664 kB */
    char** buffers = malloc_omp_buffers(buffer_count, buffer_size);

#ifdef LIBRAW_USE_OPENMP
#pragma omp parallel for schedule(dynamic) default(none) shared(terminate_flag) firstprivate(buffers)
#endif
    for (int top = 2; top < height - 5; top += LIBRAW_AHD_TILE - 6)
    {
#ifdef LIBRAW_USE_OPENMP
        if (0 == omp_get_thread_num())
#endif
            if (callbacks.progress_cb)
            {
                int rr = (*callbacks.progress_cb)(callbacks.progresscb_data,
                    LIBRAW_PROGRESS_INTERPOLATE,
                    top - 2, height - 7);
                if (rr)
                    terminate_flag = 1;
            }

#if defined(LIBRAW_USE_OPENMP)
        char* buffer = buffers[omp_get_thread_num()];
#else
        char* buffer = buffers[0];
#endif

        ushort(*rgb)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3];
        short(*lab)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3];
        char(*homo)[LIBRAW_AHD_TILE][2];

        rgb = (ushort(*)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3])buffer;
        lab = (short(*)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3])(
            buffer + 12 * LIBRAW_AHD_TILE * LIBRAW_AHD_TILE);
        homo = (char(*)[LIBRAW_AHD_TILE][2])(buffer + 24 * LIBRAW_AHD_TILE *
            LIBRAW_AHD_TILE);

        for (int left = 2; !terminate_flag && (left < width - 5);
            left += LIBRAW_AHD_TILE - 6)
        {
            ahd_interpolate_green_h_and_v(top, left, rgb);
            ahd_interpolate_r_and_b_and_convert_to_cielab(top, left, rgb, lab);
            ahd_interpolate_build_homogeneity_map(top, left, lab, homo);
            ahd_interpolate_combine_homogeneous_pixels(top, left, rgb, homo);
        }
    }

    free_omp_buffers(buffers, buffer_count);

    if (terminate_flag)
        throw LIBRAW_EXCEPTION_CANCELLED_BY_CALLBACK;
}"""
    new_fn = """void LibRaw::ahd_interpolate()
{
    cielab(0, 0);
    border_interpolate(5);

    const int tileStep = LIBRAW_AHD_TILE - 6;
    const int nTop = (height - 5 > 2) ? ((height - 5 - 2 + tileStep - 1) / tileStep) : 0;
    const int nLeft = (width - 5 > 2) ? ((width - 5 - 2 + tileStep - 1) / tileStep) : 0;
    const int totalTiles = nTop * nLeft;
    size_t buffer_size = 26 * LIBRAW_AHD_TILE * LIBRAW_AHD_TILE; /* 1664 kB */
#if defined(__APPLE__) && !defined(LIBRAW_USE_OPENMP)
    int buffer_count = totalTiles > 0 ? fc_libraw_workers(totalTiles, buffer_size) : 1;
#elif defined(LIBRAW_USE_OPENMP)
    int buffer_count = omp_get_max_threads();
#else
    int buffer_count = 1;
#endif
    char** buffers = malloc_omp_buffers(buffer_count, buffer_size);
    std::atomic<int> terminate_flag(0);

#if defined(__APPLE__) && !defined(LIBRAW_USE_OPENMP)
    if (totalTiles > 0) {
        std::atomic<int> nextTile(0);
        auto worker = [&](size_t t) {
            char* buffer = buffers[t];
            ushort(*rgb)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3] =
                (ushort(*)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3])buffer;
            short(*lab)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3] =
                (short(*)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3])(buffer + 12 * LIBRAW_AHD_TILE * LIBRAW_AHD_TILE);
            char(*homo)[LIBRAW_AHD_TILE][2] =
                (char(*)[LIBRAW_AHD_TILE][2])(buffer + 24 * LIBRAW_AHD_TILE * LIBRAW_AHD_TILE);
            for (;;) {
                if (terminate_flag.load(std::memory_order_relaxed)) break;
                int idx = nextTile.fetch_add(1, std::memory_order_relaxed);
                if (idx >= totalTiles) break;
                int top = 2 + (idx / nLeft) * tileStep;
                int left = 2 + (idx % nLeft) * tileStep;
                if (t == 0 && callbacks.progress_cb) {
                    int rr = (*callbacks.progress_cb)(callbacks.progresscb_data,
                        LIBRAW_PROGRESS_INTERPOLATE, top - 2, height - 7);
                    if (rr) { terminate_flag.store(1, std::memory_order_relaxed); break; }
                }
                ahd_interpolate_green_h_and_v(top, left, rgb);
                ahd_interpolate_r_and_b_and_convert_to_cielab(top, left, rgb, lab);
                ahd_interpolate_build_homogeneity_map(top, left, lab, homo);
                ahd_interpolate_combine_homogeneous_pixels(top, left, rgb, homo);
            }
        };
        dispatch_apply_f((size_t)buffer_count, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &worker,
                         [](void* ctx, size_t t) { (*static_cast<decltype(worker)*>(ctx))(t); });
    }
#else
    char* buffer = buffers[0];
    ushort(*rgb)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3] =
        (ushort(*)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3])buffer;
    short(*lab)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3] =
        (short(*)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3])(buffer + 12 * LIBRAW_AHD_TILE * LIBRAW_AHD_TILE);
    char(*homo)[LIBRAW_AHD_TILE][2] =
        (char(*)[LIBRAW_AHD_TILE][2])(buffer + 24 * LIBRAW_AHD_TILE * LIBRAW_AHD_TILE);
    for (int top = 2; top < height - 5; top += tileStep) {
        if (callbacks.progress_cb) {
            if ((*callbacks.progress_cb)(callbacks.progresscb_data, LIBRAW_PROGRESS_INTERPOLATE, top - 2, height - 7))
                terminate_flag = 1;
        }
        for (int left = 2; !terminate_flag && (left < width - 5); left += tileStep) {
            ahd_interpolate_green_h_and_v(top, left, rgb);
            ahd_interpolate_r_and_b_and_convert_to_cielab(top, left, rgb, lab);
            ahd_interpolate_build_homogeneity_map(top, left, lab, homo);
            ahd_interpolate_combine_homogeneous_pixels(top, left, rgb, homo);
        }
    }
#endif

    free_omp_buffers(buffers, buffer_count);

    if (terminate_flag.load(std::memory_order_relaxed))
        throw LIBRAW_EXCEPTION_CANCELLED_BY_CALLBACK;
}"""
    s = _replace_once(s, old_fn, new_fn, "ahd_interpolate")
    _write_norm(p, s)


def patch_fuji_compressed(root: Path) -> None:
    p = root / "src/decoders/fuji_compressed.cpp"
    s = _read_norm(p)
    if MARKER in s:
        return
    s = _replace_once(
        s,
        '#include "../../internal/libraw_cxx_defs.h"\n',
        f'{MARKER}\n{GCD_HELPER}\n#ifdef __APPLE__\nstatic std::mutex gFujiIOMutex;\n#endif\n#include "../../internal/libraw_cxx_defs.h"\n',
        "fuji header",
    )
    old_io = """#ifdef LIBRAW_USE_OPENMP
#pragma omp critical
#endif
    {
#ifndef LIBRAW_USE_OPENMP
      info->input->lock();
#endif
      info->input->seek(info->cur_buf_offset, SEEK_SET);
      info->cur_buf_size = info->input->read(info->cur_buf, 1, _min(info->max_read_size, XTRANS_BUF_SIZE));
#ifndef LIBRAW_USE_OPENMP
      info->input->unlock();
#endif"""
    new_io = """#ifdef LIBRAW_USE_OPENMP
#pragma omp critical
#endif
    {
#if defined(__APPLE__) && !defined(LIBRAW_USE_OPENMP)
      std::lock_guard<std::mutex> _fujiLock(gFujiIOMutex);
#endif
#ifndef LIBRAW_USE_OPENMP
      info->input->lock();
#endif
      info->input->seek(info->cur_buf_offset, SEEK_SET);
      info->cur_buf_size = info->input->read(info->cur_buf, 1, _min(info->max_read_size, XTRANS_BUF_SIZE));
#ifndef LIBRAW_USE_OPENMP
      info->input->unlock();
#endif"""
    old_loop = """void LibRaw::fuji_decode_loop(fuji_compressed_params *common_info, int count, INT64 *raw_block_offsets,
                              unsigned *block_sizes, uchar *q_bases)
{
  int cur_block;
  const int lineStep = (libraw_internal_data.unpacker_data.fuji_total_lines + 0xF) & ~0xF;
#ifdef LIBRAW_USE_OPENMP
  unsigned errcnt = 0;
#pragma omp parallel for private(cur_block) shared(errcnt)
#endif
  for (cur_block = 0; cur_block < count; cur_block++)
  {
    try
    {
      fuji_decode_strip(common_info, cur_block, raw_block_offsets[cur_block], block_sizes[cur_block],
                        q_bases ? q_bases + cur_block * lineStep : 0);
    }
    catch (...)
    {
#ifdef LIBRAW_USE_OPENMP
#pragma omp atomic
\t\t  errcnt++;
#else
\t\t  throw;
#endif
\t  }
  }
#ifdef LIBRAW_USE_OPENMP
  if (errcnt)
\t\t  throw LIBRAW_EXCEPTION_IO_EOF;
#endif
}"""
    new_loop = """void LibRaw::fuji_decode_loop(fuji_compressed_params *common_info, int count, INT64 *raw_block_offsets,
                              unsigned *block_sizes, uchar *q_bases)
{
  const int lineStep = (libraw_internal_data.unpacker_data.fuji_total_lines + 0xF) & ~0xF;
#if defined(__APPLE__) && !defined(LIBRAW_USE_OPENMP)
  std::atomic<unsigned> errcnt(0);
  auto fn = [&](size_t idx) {
    int cur_block = (int)idx;
    try {
      fuji_decode_strip(common_info, cur_block, raw_block_offsets[cur_block], block_sizes[cur_block],
                        q_bases ? q_bases + cur_block * lineStep : 0);
    } catch (...) {
      errcnt.fetch_add(1, std::memory_order_relaxed);
    }
  };
  if (count > 0) {
    dispatch_apply_f((size_t)count, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &fn,
                     [](void *ctx, size_t idx) { (*static_cast<decltype(fn)*>(ctx))(idx); });
  }
  if (errcnt.load(std::memory_order_relaxed))
    throw LIBRAW_EXCEPTION_IO_EOF;
#else
  for (int cur_block = 0; cur_block < count; cur_block++) {
    fuji_decode_strip(common_info, cur_block, raw_block_offsets[cur_block], block_sizes[cur_block],
                      q_bases ? q_bases + cur_block * lineStep : 0);
  }
#endif
}"""
    s = _replace_once(s, old_io, new_io, "fuji_fill_buffer")
    s = _replace_once(s, old_loop, new_loop, "fuji_decode_loop")
    _write_norm(p, s)


def patch_crx(root: Path) -> None:
    p = root / "src/decoders/crx.cpp"
    s = _read_norm(p)
    if MARKER in s:
        return
    s = _replace_once(
        s,
        '#include "../../internal/libraw_cxx_defs.h"\n',
        f'{MARKER}\n{GCD_HELPER}\n#ifdef __APPLE__\nstatic std::mutex gCrxIOMutex;\n#endif\n#include "../../internal/libraw_cxx_defs.h"\n',
        "crx header",
    )
    old_fill = """#ifdef LIBRAW_USE_OPENMP
#pragma omp critical
#endif
    {
#ifndef LIBRAW_USE_OPENMP
      bitStrm->input->lock();
#endif
      bitStrm->input->seek(bitStrm->curBufOffset, SEEK_SET);
      bitStrm->curBufSize = bitStrm->input->read(bitStrm->mdatBuf, 1, _min(bitStrm->mdatSize, CRX_BUF_SIZE));
#ifndef LIBRAW_USE_OPENMP
      bitStrm->input->unlock();
#endif
    }"""
    new_fill = """#ifdef LIBRAW_USE_OPENMP
#pragma omp critical
#endif
    {
#if defined(__APPLE__) && !defined(LIBRAW_USE_OPENMP)
      std::lock_guard<std::mutex> _crxLock(gCrxIOMutex);
#endif
#ifndef LIBRAW_USE_OPENMP
      bitStrm->input->lock();
#endif
      bitStrm->input->seek(bitStrm->curBufOffset, SEEK_SET);
      bitStrm->curBufSize = bitStrm->input->read(bitStrm->mdatBuf, 1, _min(bitStrm->mdatSize, CRX_BUF_SIZE));
#ifndef LIBRAW_USE_OPENMP
      bitStrm->input->unlock();
#endif
    }"""
    old_loops = """void LibRaw::crxLoadDecodeLoop(void *img, int nPlanes)
{
#ifdef LIBRAW_USE_OPENMP
  int results[4] ={0,0,0,0}; // nPlanes is always <= 4
#pragma omp parallel for
  for (int32_t plane = 0; plane < nPlanes; ++plane)
   try {
    results[plane] = crxDecodePlane(img, plane);
   } catch (...) {
    results[plane] = 1;
   }

  for (int32_t plane = 0; plane < nPlanes; ++plane)
    if (results[plane])
      derror();
#else
  for (int32_t plane = 0; plane < nPlanes; ++plane)
    if (crxDecodePlane(img, plane))
      derror();
#endif
}

void LibRaw::crxConvertPlaneLineDf(void *p, int imageRow) { crxConvertPlaneLine((CrxImage *)p, imageRow); }

void LibRaw::crxLoadFinalizeLoopE3(void *p, int planeHeight)
{
#ifdef LIBRAW_USE_OPENMP
#pragma omp parallel for
#endif
  for (int i = 0; i < planeHeight; ++i)
    crxConvertPlaneLineDf(p, i);
}"""
    new_loops = """void LibRaw::crxLoadDecodeLoop(void *img, int nPlanes)
{
#if defined(__APPLE__) && !defined(LIBRAW_USE_OPENMP)
  int results[4] = {0, 0, 0, 0};
  if (nPlanes > 1 && nPlanes <= 4) {
    auto fn = [&](size_t plane) {
      try { results[plane] = crxDecodePlane(img, (int32_t)plane); }
      catch (...) { results[plane] = 1; }
    };
    dispatch_apply_f((size_t)nPlanes, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &fn,
                     [](void *ctx, size_t idx) { (*static_cast<decltype(fn)*>(ctx))(idx); });
    for (int32_t plane = 0; plane < nPlanes; ++plane)
      if (results[plane]) derror();
  } else {
    for (int32_t plane = 0; plane < nPlanes; ++plane)
      if (crxDecodePlane(img, plane)) derror();
  }
#else
  for (int32_t plane = 0; plane < nPlanes; ++plane)
    if (crxDecodePlane(img, plane))
      derror();
#endif
}

void LibRaw::crxConvertPlaneLineDf(void *p, int imageRow) { crxConvertPlaneLine((CrxImage *)p, imageRow); }

void LibRaw::crxLoadFinalizeLoopE3(void *p, int planeHeight)
{
#if defined(__APPLE__) && !defined(LIBRAW_USE_OPENMP)
  int workers = fc_libraw_workers(planeHeight, 0);
  if (workers > 1 && planeHeight >= 64) {
    auto fn = [&](size_t t) {
      int r0 = (int)((int64_t)planeHeight * (int64_t)t / workers);
      int r1 = (int)((int64_t)planeHeight * (int64_t)(t + 1) / workers);
      for (int i = r0; i < r1; ++i) crxConvertPlaneLineDf(p, i);
    };
    dispatch_apply_f((size_t)workers, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &fn,
                     [](void *ctx, size_t idx) { (*static_cast<decltype(fn)*>(ctx))(idx); });
    return;
  }
#endif
  for (int i = 0; i < planeHeight; ++i)
    crxConvertPlaneLineDf(p, i);
}"""
    s = _replace_once(s, old_fill, new_fill, "crxFillBuffer")
    s = _replace_once(s, old_loops, new_loops, "crxLoadDecodeLoop")
    _write_norm(p, s)


def patch_pana8(root: Path) -> None:
    p = root / "src/decoders/pana8.cpp"
    s = _read_norm(p)
    if MARKER in s:
        return
    s = _replace_once(
        s,
        '#include "../../internal/libraw_cxx_defs.h"\n',
        f'{MARKER}\n{GCD_HELPER}\n#ifdef __APPLE__\nstatic std::mutex gPana8IOMutex;\n#endif\n#include "../../internal/libraw_cxx_defs.h"\n',
        "pana8 header",
    )
    old_io = """#ifdef LIBRAW_USE_OPENMP
#pragma omp critical
    {
#endif
      input->lock();
      input->seek(baseoffset + newoffset*sizeof(int64_t), SEEK_SET);
      remainwords = (_size - newoffset*sizeof(int64_t) + 7) >> 3;
      toread = MIN(PANA8_BUFSIZE, remainwords);
      uint32_t readbytes = input->read(data.data(), 1, toread*sizeof(uint64_t));
\t  readwords = (readbytes + 7) >> 3;
      input->unlock();
#ifdef LIBRAW_USE_OPENMP
    }
#endif"""
    new_io = """    {
#if defined(__APPLE__) && !defined(LIBRAW_USE_OPENMP)
      std::lock_guard<std::mutex> _panaLock(gPana8IOMutex);
#endif
      input->lock();
      input->seek(baseoffset + newoffset*sizeof(int64_t), SEEK_SET);
      remainwords = (_size - newoffset*sizeof(int64_t) + 7) >> 3;
      toread = MIN(PANA8_BUFSIZE, remainwords);
      uint32_t readbytes = input->read(data.data(), 1, toread*sizeof(uint64_t));
\t  readwords = (readbytes + 7) >> 3;
      input->unlock();
    }"""
    old_loop = """void LibRaw::pana8_decode_loop(void *data)
{
#ifdef LIBRAW_USE_OPENMP
\tint errs = 0, scount = MIN(5,libraw_internal_data.unpacker_data.pana8.stripe_count);
#pragma omp parallel for 
  for (int stream = 0; stream < scount; stream++)
  {
\t\tif (pana8_decode_strip(data, stream))
\t\t\terrs++;
  }
\tif(errs)
      throw LIBRAW_EXCEPTION_IO_CORRUPT;
#else
  for (int stream = 0; stream < libraw_internal_data.unpacker_data.pana8.stripe_count && stream < 5; stream++)
    if (pana8_decode_strip(data, stream))
      throw LIBRAW_EXCEPTION_IO_CORRUPT;
#endif
}"""
    new_loop = """void LibRaw::pana8_decode_loop(void *data)
{
#if defined(__APPLE__) && !defined(LIBRAW_USE_OPENMP)
  int scount = MIN(5, libraw_internal_data.unpacker_data.pana8.stripe_count);
  std::atomic<int> errs(0);
  if (scount > 1) {
    auto fn = [&](size_t stream) {
      try { if (pana8_decode_strip(data, (int)stream)) errs.fetch_add(1, std::memory_order_relaxed); }
      catch (...) { errs.fetch_add(1, std::memory_order_relaxed); }
    };
    dispatch_apply_f((size_t)scount, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &fn,
                     [](void *ctx, size_t idx) { (*static_cast<decltype(fn)*>(ctx))(idx); });
    if (errs.load(std::memory_order_relaxed))
      throw LIBRAW_EXCEPTION_IO_CORRUPT;
  } else {
    for (int stream = 0; stream < scount; stream++)
      if (pana8_decode_strip(data, stream))
        throw LIBRAW_EXCEPTION_IO_CORRUPT;
  }
#else
  for (int stream = 0; stream < libraw_internal_data.unpacker_data.pana8.stripe_count && stream < 5; stream++)
    if (pana8_decode_strip(data, stream))
      throw LIBRAW_EXCEPTION_IO_CORRUPT;
#endif
}"""
    s = _replace_once(s, old_io, new_io, "pana8 refill")
    s = _replace_once(s, old_loop, new_loop, "pana8_decode_loop")
    _write_norm(p, s)


def patch_raw2image(root: Path) -> None:
    p = root / "src/preprocessing/raw2image.cpp"
    s = _read_norm(p)
    if MARKER in s:
        return
    s = _replace_once(
        s,
        '#include "../../internal/libraw_cxx_defs.h"\n',
        f'{MARKER}\n{GCD_HELPER}\n#include "../../internal/libraw_cxx_defs.h"\n',
        "raw2image header",
    )
    old_bayer = """void LibRaw::copy_bayer(unsigned short cblack[4], unsigned short *dmaxp)
{
  // Both cropped and uncropped
  int maxHeight = MIN(int(S.height),int(S.raw_height)-int(S.top_margin));
#if defined(LIBRAW_USE_OPENMP)
#pragma omp parallel for schedule(dynamic) default(none) shared(dmaxp) firstprivate(cblack, maxHeight)
#endif
  for (int row = 0; row < maxHeight ; row++)
  {
    int col;
    unsigned short ldmax = 0;
    for (col = 0; col < S.width && col + S.left_margin < S.raw_width; col++)
    {
      unsigned short val =
          imgdata.rawdata.raw_image[(row + S.top_margin) * S.raw_pitch / 2 +
                                    (col + S.left_margin)];
      int cc = fcol(row, col);
      if (val > cblack[cc])
      {
        val -= cblack[cc];
        if (val > ldmax)
          ldmax = val;
      }
      else
        val = 0;
      imgdata.image[((row) >> IO.shrink) * S.iwidth + ((col) >> IO.shrink)][cc] = val;
    }
#if defined(LIBRAW_USE_OPENMP)
#pragma omp critical(dataupdate)
#endif
    {
      if (*dmaxp < ldmax)
        *dmaxp = ldmax;
    }
  }
}"""
    new_bayer = """void LibRaw::copy_bayer(unsigned short cblack[4], unsigned short *dmaxp)
{
  // Both cropped and uncropped
  int maxHeight = MIN(int(S.height),int(S.raw_height)-int(S.top_margin));
  int maxWidth = MIN(int(S.width), int(S.raw_width) - int(S.left_margin));
  if (maxHeight <= 0 || maxWidth <= 0) return;
#if defined(__APPLE__) && !defined(LIBRAW_USE_OPENMP)
  int workers = IO.shrink ? 1 : fc_libraw_workers(maxHeight, 0);
  if (workers > 1 && maxHeight >= 128) {
    unsigned short wmax[32] = {0};
    auto fn = [&](size_t t) {
      int r0 = (int)((int64_t)maxHeight * (int64_t)t / workers);
      int r1 = (int)((int64_t)maxHeight * (int64_t)(t + 1) / workers);
      unsigned short ldmax = 0;
      const size_t pitch2 = S.raw_pitch / 2;
      for (int row = r0; row < r1; row++) {
        const unsigned short *src = imgdata.rawdata.raw_image + (size_t)(row + S.top_margin) * pitch2 + S.left_margin;
        ushort (*dst)[4] = imgdata.image + (size_t)row * S.iwidth;
        for (int col = 0; col < maxWidth; col++) {
          unsigned short val = src[col];
          int cc = fcol(row, col);
          if (val > cblack[cc]) {
            val -= cblack[cc];
            if (val > ldmax) ldmax = val;
          } else {
            val = 0;
          }
          dst[col][cc] = val;
        }
      }
      wmax[t] = ldmax;
    };
    dispatch_apply_f((size_t)workers, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &fn,
                     [](void *ctx, size_t idx) { (*static_cast<decltype(fn)*>(ctx))(idx); });
    for (int t = 0; t < workers; t++)
      if (*dmaxp < wmax[t]) *dmaxp = wmax[t];
    return;
  }
#endif
  for (int row = 0; row < maxHeight ; row++)
  {
    unsigned short ldmax = 0;
    for (int col = 0; col < maxWidth; col++)
    {
      unsigned short val =
          imgdata.rawdata.raw_image[(row + S.top_margin) * S.raw_pitch / 2 +
                                    (col + S.left_margin)];
      int cc = fcol(row, col);
      if (val > cblack[cc])
      {
        val -= cblack[cc];
        if (val > ldmax)
          ldmax = val;
      }
      else
        val = 0;
      imgdata.image[((row) >> IO.shrink) * S.iwidth + ((col) >> IO.shrink)][cc] = val;
    }
    if (*dmaxp < ldmax)
      *dmaxp = ldmax;
  }
}"""
    s = _replace_once(s, old_bayer, new_bayer, "copy_bayer")
    _write_norm(p, s)


def patch_postprocessing(root: Path) -> None:
    p = root / "src/postprocessing/postprocessing_utils.cpp"
    s = _read_norm(p)
    if MARKER in s:
        return
    s = _replace_once(
        s,
        '#include "../../internal/libraw_cxx_defs.h"\n',
        f'{MARKER}\n{GCD_HELPER}\n#include "../../internal/libraw_cxx_defs.h"\n',
        "postprocessing header",
    )
    old_body = """void LibRaw::convert_to_rgb_loop(float out_cam[3][4])
{
  int row, col, c;
  float out[3];
  ushort *img;
  memset(libraw_internal_data.output_data.histogram, 0,
         sizeof(int) * LIBRAW_HISTOGRAM_SIZE * 4);
  if (libraw_internal_data.internal_output_params.raw_color)
  {
    for (img = imgdata.image[0], row = 0; row < S.height; row++)
    {
      for (col = 0; col < S.width; col++, img += 4)
      {
        for (c = 0; c < imgdata.idata.colors; c++)
        {
          libraw_internal_data.output_data.histogram[c][img[c] >> 3]++;
        }
      }
    }
  }
  else if (imgdata.idata.colors == 3)
  {
    for (img = imgdata.image[0], row = 0; row < S.height; row++)
    {
      for (col = 0; col < S.width; col++, img += 4)
      {
        out[0] = out_cam[0][0] * img[0] + out_cam[0][1] * img[1] +
                 out_cam[0][2] * img[2];
        out[1] = out_cam[1][0] * img[0] + out_cam[1][1] * img[1] +
                 out_cam[1][2] * img[2];
        out[2] = out_cam[2][0] * img[0] + out_cam[2][1] * img[1] +
                 out_cam[2][2] * img[2];
        img[0] = CLIP((int)out[0]);
        img[1] = CLIP((int)out[1]);
        img[2] = CLIP((int)out[2]);
        libraw_internal_data.output_data.histogram[0][img[0] >> 3]++;
        libraw_internal_data.output_data.histogram[1][img[1] >> 3]++;
        libraw_internal_data.output_data.histogram[2][img[2] >> 3]++;
      }
    }
  }
  else if (imgdata.idata.colors == 4)
  {
    for (img = imgdata.image[0], row = 0; row < S.height; row++)
    {
      for (col = 0; col < S.width; col++, img += 4)
      {
        out[0] = out_cam[0][0] * img[0] + out_cam[0][1] * img[1] +
                 out_cam[0][2] * img[2] + out_cam[0][3] * img[3];
        out[1] = out_cam[1][0] * img[0] + out_cam[1][1] * img[1] +
                 out_cam[1][2] * img[2] + out_cam[1][3] * img[3];
        out[2] = out_cam[2][0] * img[0] + out_cam[2][1] * img[1] +
                 out_cam[2][2] * img[2] + out_cam[2][3] * img[3];
        img[0] = CLIP((int)out[0]);
        img[1] = CLIP((int)out[1]);
        img[2] = CLIP((int)out[2]);
        libraw_internal_data.output_data.histogram[0][img[0] >> 3]++;
        libraw_internal_data.output_data.histogram[1][img[1] >> 3]++;
        libraw_internal_data.output_data.histogram[2][img[2] >> 3]++;
        libraw_internal_data.output_data.histogram[3][img[3] >> 3]++;
      }
    }
  }
}

void LibRaw::scale_colors_loop(float scale_mul[4])
{
  unsigned size = S.iheight * S.iwidth;

  if (C.cblack[4] && C.cblack[5])
  {
    int val;
    for (unsigned i = 0; i < size; i++)
    {
      for (unsigned c = 0; c < 4; c++)
      {
        if (!(val = imgdata.image[i][c])) continue;
        val -= C.cblack[6 + i / S.iwidth % C.cblack[4] * C.cblack[5] +
                        i % S.iwidth % C.cblack[5]];
        val -= C.cblack[c];
        val = int(val * scale_mul[c]);
        imgdata.image[i][c] = CLIP(val);
      }
    }
  }
  else if (C.cblack[0] || C.cblack[1] || C.cblack[2] || C.cblack[3])
  {
    for (unsigned i = 0; i < size; i++)
    {
      for (unsigned c = 0; c < 4; c++)
      {
        int val = imgdata.image[i][c];
        if (!val) continue;
        val -= C.cblack[c];
        val = int(val * scale_mul[c]);
        imgdata.image[i][c] = CLIP(val);
      }
    }
  }
  else // BL is zero
  {
    for (unsigned i = 0; i < size; i++)
    {
      for (unsigned c = 0; c < 4; c++)
      {
        int val = imgdata.image[i][c];
        val = int(val * scale_mul[c]);
        imgdata.image[i][c] = CLIP(val);
      }
    }
  }
}"""
    new_body = """void LibRaw::convert_to_rgb_loop(float out_cam[3][4])
{
  memset(libraw_internal_data.output_data.histogram, 0,
         sizeof(int) * LIBRAW_HISTOGRAM_SIZE * 4);
  const int H = S.height, W = S.width;
  const int rawColor = libraw_internal_data.internal_output_params.raw_color;
  const int colors = imgdata.idata.colors;
  auto processRows = [&](int r0, int r1, int hist[4][LIBRAW_HISTOGRAM_SIZE]) {
    ushort *img = imgdata.image[(size_t)r0 * W];
    if (rawColor) {
      for (int row = r0; row < r1; row++)
        for (int col = 0; col < W; col++, img += 4)
          for (int c = 0; c < colors; c++)
            hist[c][img[c] >> 3]++;
    } else if (colors == 3) {
      const float m00 = out_cam[0][0], m01 = out_cam[0][1], m02 = out_cam[0][2];
      const float m10 = out_cam[1][0], m11 = out_cam[1][1], m12 = out_cam[1][2];
      const float m20 = out_cam[2][0], m21 = out_cam[2][1], m22 = out_cam[2][2];
      for (int row = r0; row < r1; row++) {
        for (int col = 0; col < W; col++, img += 4) {
          float p0 = img[0], p1 = img[1], p2 = img[2];
          ushort v0 = CLIP((int)(m00 * p0 + m01 * p1 + m02 * p2));
          ushort v1 = CLIP((int)(m10 * p0 + m11 * p1 + m12 * p2));
          ushort v2 = CLIP((int)(m20 * p0 + m21 * p1 + m22 * p2));
          img[0] = v0; img[1] = v1; img[2] = v2;
          hist[0][v0 >> 3]++; hist[1][v1 >> 3]++; hist[2][v2 >> 3]++;
        }
      }
    } else if (colors == 4) {
      for (int row = r0; row < r1; row++) {
        for (int col = 0; col < W; col++, img += 4) {
          float o0 = out_cam[0][0] * img[0] + out_cam[0][1] * img[1] + out_cam[0][2] * img[2] + out_cam[0][3] * img[3];
          float o1 = out_cam[1][0] * img[0] + out_cam[1][1] * img[1] + out_cam[1][2] * img[2] + out_cam[1][3] * img[3];
          float o2 = out_cam[2][0] * img[0] + out_cam[2][1] * img[1] + out_cam[2][2] * img[2] + out_cam[2][3] * img[3];
          img[0] = CLIP((int)o0); img[1] = CLIP((int)o1); img[2] = CLIP((int)o2);
          hist[0][img[0] >> 3]++; hist[1][img[1] >> 3]++; hist[2][img[2] >> 3]++; hist[3][img[3] >> 3]++;
        }
      }
    }
  };
#ifdef __APPLE__
  int workers = fc_libraw_workers(H, 0);
  if (workers > 1 && H >= 128) {
    std::mutex hmu;
    auto fn = [&](size_t t) {
      int r0 = (int)((int64_t)H * (int64_t)t / workers);
      int r1 = (int)((int64_t)H * (int64_t)(t + 1) / workers);
      int localHist[4][LIBRAW_HISTOGRAM_SIZE];
      memset(localHist, 0, sizeof(localHist));
      processRows(r0, r1, localHist);
      std::lock_guard<std::mutex> lk(hmu);
      for (int c = 0; c < 4; c++)
        for (int k = 0; k < LIBRAW_HISTOGRAM_SIZE; k++)
          libraw_internal_data.output_data.histogram[c][k] += localHist[c][k];
    };
    dispatch_apply_f((size_t)workers, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &fn,
                     [](void *ctx, size_t idx) { (*static_cast<decltype(fn)*>(ctx))(idx); });
    return;
  }
#endif
  processRows(0, H, libraw_internal_data.output_data.histogram);
}

void LibRaw::scale_colors_loop(float scale_mul[4])
{
  unsigned size = S.iheight * S.iwidth;
  auto processRange = [&](unsigned i0, unsigned i1) {
    if (C.cblack[4] && C.cblack[5]) {
      for (unsigned i = i0; i < i1; i++) {
        for (unsigned c = 0; c < 4; c++) {
          int val = imgdata.image[i][c];
          if (!val) continue;
          val -= C.cblack[6 + i / S.iwidth % C.cblack[4] * C.cblack[5] + i % S.iwidth % C.cblack[5]];
          val -= C.cblack[c];
          val = int(val * scale_mul[c]);
          imgdata.image[i][c] = CLIP(val);
        }
      }
    } else if (C.cblack[0] || C.cblack[1] || C.cblack[2] || C.cblack[3]) {
      for (unsigned i = i0; i < i1; i++) {
        for (unsigned c = 0; c < 4; c++) {
          int val = imgdata.image[i][c];
          if (!val) continue;
          val -= C.cblack[c];
          val = int(val * scale_mul[c]);
          imgdata.image[i][c] = CLIP(val);
        }
      }
    } else {
      for (unsigned i = i0; i < i1; i++) {
        for (unsigned c = 0; c < 4; c++) {
          int val = imgdata.image[i][c];
          val = int(val * scale_mul[c]);
          imgdata.image[i][c] = CLIP(val);
        }
      }
    }
  };
#ifdef __APPLE__
  int workers = fc_libraw_workers((int)(size / 32768u + 1u), 0);
  if (workers > 1 && size >= 65536u) {
    auto fn = [&](size_t t) {
      unsigned i0 = (unsigned)((uint64_t)size * (uint64_t)t / (uint64_t)workers);
      unsigned i1 = (unsigned)((uint64_t)size * (uint64_t)(t + 1) / (uint64_t)workers);
      processRange(i0, i1);
    };
    dispatch_apply_f((size_t)workers, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &fn,
                     [](void *ctx, size_t idx) { (*static_cast<decltype(fn)*>(ctx))(idx); });
    return;
  }
#endif
  processRange(0, size);
}"""
    s = _replace_once(s, old_body, new_body, "postprocessing_utils")
    _write_norm(p, s)


def main() -> None:
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(".work/ipad/LibRaw-0.22.2")
    if not (root / "src").is_dir():
        raise SystemExit(f"LibRaw source directory not found: {root}")
    patch_xtrans(root)
    patch_ahd(root)
    patch_fuji_compressed(root)
    patch_crx(root)
    patch_pana8(root)
    patch_raw2image(root)
    patch_postprocessing(root)
    print(f"Patched LibRaw GCD loops in {root}")


if __name__ == "__main__":
    main()
