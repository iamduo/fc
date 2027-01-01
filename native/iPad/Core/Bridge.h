#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// All buffers are tightly packed, top row first. Each stock belongs to
// one serial rendering queue because the printer lamp cache is mutable.
void *pad_stock(const char *file);
void *pad_stock_mode(const char *file, int oneLight);
void *pad_stock_paper(const char *file, const char *paper, int oneLight);
void *pad_stock_paper_fidelity(const char *file, const char *paper, int oneLight, int asymDir, int twoPopGrain);
// Per-render XYZ projection. NULL restores the original Lab Scan matrix.
void pad_slide_view(void *stock, const float *lightbox);
// Opt-in Display P3 Wide-Gamut and Optical EDR Lightbox output space.
// outputSpace: 0 = sRGB SDR [0,1], 1 = Display P3 SDR [0,1],
//              2 = Optical EDR 2.5x (Rec.2100 PQ 16-bit), 3 = Optical EDR 4.0x (Rec.2100 PQ 16-bit).
// lightboxMat: optional 9-float slide lightbox XYZ->sRGB matrix (NULL for Lab Scan / non-slides).
int pad_stock_set_output_space(void *stock, int outputSpace, const float *lightboxMat);
void pad_encode_space(const float *linear, int pixels, int outputSpace, uint16_t *rgba);
// Opt-in Optical Lab configuration attached to a serial stock instance.
// All fields default to 0 (legacy/normal/daylight -> bit-identical to prior builds).
// acutanceMode: 0 = legacy coupled diffusion, 1 = MF2A decoupled density-space tanh acutance
// lensGlass:    0 = off, 1 = subtle (1.2% VG + 2.2% SB), 2 = vintage (2.5% VG + 4.5% SB)
// devProcess:  -1 = Zone N-1 pull (0.78x, +1 EV), 0 = normal, 1 = +1 push, 2 = +2 push
// sceneLight:   0 = daylight (D55), 1 = tungsten (3200K), 2 = fluorescent (FL11),
//               3 = warm LED (LED-B3), 4 = sodium (HP1)
int pad_stock_set_optical_lab(void *stock, const char *fcpPath,
                              int acutanceMode, int lensGlass,
                              int devProcess, int sceneLight);
// Optional full-frame linear veiling-glare field for seamless 1:1 subregion renders
// when lensGlass > 0. Pass NULL to clear.
void pad_stock_set_vg_field(void *stock, const float *rgb, int w, int h);
// Opt-in Enlarger-Space Optical Dodge & Burn (10 floats: grad_ev, grad_y, grad_feather,
// grad_angle, rad_ev, rad_x, rad_y, rad_radius, rad_feather, rad_invert). Pass NULL to clear.
int pad_stock_set_enlarger_burn(void *stock, const float *params10);
// Opt-in B&W Silver-Gelatin Multigrade Baryta Fiber paper configuration (B&W stocks only).
// paperGrade: 0.0..5.0 (default 2.0), bwTone: 0 = neutral_fb, 1 = warmtone_fb, 2 = selenium_fb.
int pad_stock_set_bw_paper(void *stock, double paperGrade, int bwTone);
// Opt-in B&W physical Split-Grade VC paper (Grade 0 soft + Grade 5 hard dual exposure).
// splitActive: 0 = single grade, 1 = split-grade (splitSoft/splitHard in -2.0..+2.0 EV).
int pad_stock_set_bw_paper_split(void *stock, double paperGrade, int bwTone,
                                 int splitActive, double splitSoft, double splitHard);
void *pad_stock_timed(const char *file, const double *sceneWB);
void *pad_stock_timed_paper(const char *file, const char *paper, const double *sceneWB);
void *pad_stock_timed_paper_fidelity(const char *file, const char *paper, const double *sceneWB, int asymDir, int twoPopGrain);
void *pad_stock_timed_from(void *baseStock, const double *sceneWB);
// RGB records × eight Stock Lab controls, then interlayer interaction.
// Profile = three 81-band sensitivities, three dyes and three 97-point curves.
void *pad_draft(const char *file, const double *changes, double *profile);
void *pad_draft_paper(const char *file, const char *paper, const double *changes, double *profile);
void *pad_draft_from(void *baseStock, const char *file, const double *changes, double *profile);
void pad_close(void *stock);
void *pad_scene_create(const float *rgb, int w, int h, const double *boxes, int count);
void pad_scene_close(void *scene);
int pad_meter_scene(void *stock, const void *scene, const char *intent, int locks,
                    const double *manual, int limited, double *result, char *reason, int capacity);
int pad_meter_scene_ext(void *stock, const void *scene, const char *intent, int locks,
                        const double *manual, int limited, double *result11, char *reason, int capacity);
double pad_preview_gain(void *stock, double gate, int source, int display);
// controls = film EV, print EV, warmth, tint, grain, halation, diffusion, gate mm,
// area-grain multiplier (zero preserves the original point-sampled kernel)
int pad_render(void *stock, const float *rgb, int w, int h, const double *controls,
               uint32_t seed, int filter, float *linear_srgb);
// Reusable CPU preview cache owning one immutable input raster. Caches optical
// exposure, film density, and pre-filtered grain fields across interactive edits
// (exposure, print, warmth, tint, scan finish) using the persistent thread pool.
void *pad_cpu_preview_create(const float *rgb, int w, int h);
void pad_cpu_preview_close(void *preview);
int pad_cpu_preview_render(void *preview, void *stock, const double *controls,
                           uint32_t seed, int filter, const float *scan_params28,
                           float *linear_srgb);
int pad_scan_apply_linear(float *rgb, int w, int h, const float *scan_params28, int apply_gamut);
int pad_render_pregamut(void *stock, const float *rgb, int w, int h, const double *controls,
                        uint32_t seed, int filter, float *pregamut_srgb);
int pad_render_scan(void *stock, const float *rgb, int w, int h, const double *controls,
                    uint32_t seed, int filter, const float *scan_params28, float *linear_srgb);
int pad_scan_detail_margin(const float *params28);
int pad_scan_optical_margin(void *stock, int fullW, int fullH, const double *controls);
int pad_render_scan_tile(void *stock, const float *tile_rgb, int tileW, int tileH,
                         int originX, int originY, int fullW, int fullH,
                         const double *controls, uint32_t seed, int filter,
                         const float *scan_params28, float *linear_srgb);
int pad_scan_scopes(const float *final_rgb, const float *pregamut_rgb, int w, int h,
                    const float *params28,
                    float *hist_r64, float *hist_g64, float *hist_b64,
                    float *hist_l64, float *hist_in64,
                    float *wf_luma, float *wf_r, float *wf_g, float *wf_b,
                    float *vec_grid, float *zone_casts6);
int pad_scan_clipping_stats(const float *linear_rgb, int count, const float *params28, float *out_stats10);
void pad_scan_clipping_overlay(uint16_t *rgba16, int count);
int pad_scan_sample_neutral(const float *pregamut_rgb, int w, int h, float x, float y, float radius,
                            float *out11, int *status);
int pad_scan_suggest_balance(const float *pregamut_rgb, int w, int h, float *out6, int *withheld_code);
// Measure read-only scene lighting evidence via pad::Scene (mirrors scene.py).
// out11: [scene_warmth, scene_tint, confidence, support, spread,
//         regional_disagreement, edge_disagreement, mixed_flag,
//         dark_fraction, highlight_fraction, ev_p50].
int pad_measure_scene_evidence(const float *rgb, int w, int h,
                               const double *subject4, double *out11);
void pad_scan_tonal_mask(uint16_t *rgba16, int count, float sh_end, float hi_start, float feather, int zone);
// A preview owns one immutable input. The returned shared Metal buffer
// stays alive independently until Core Graphics releases its provider.
void *pad_gpu_create(const float *rgb, int w, int h);
void pad_gpu_close(void *preview);
void *pad_gpu_render(void *preview, void *stock, const double *controls, uint32_t seed,
                     int filter, const uint16_t **rgba);
void *pad_gpu_render_scan(void *preview, void *stock, const double *controls, uint32_t seed,
                          int filter, const float *scan_params28, const uint16_t **rgba);
void pad_gpu_release(void *surface);
int pad_gpu_render_region(const float *rgb, int fullW, int fullH, uint64_t sourceToken,
                          int x0, int y0, int regionW, int regionH, int dstW, int dstH,
                          void *stock, uint64_t stockToken, const double *controls, uint32_t seed, int filter,
                          uint16_t *outRGBA);
// A synchronous zoom pass owns one unpacked RAW. Eligible Bayer sources
// develop each tile on demand. Open, copy and close on the same thread.
typedef struct PadZoomRaw PadZoomRaw;
// Independent reversal models have their own immutable, CPU-only renderer.
// Pass one source (linear RGB or streamed RAW). The same entry point develops
// whole prints and inspection regions with grain in full-frame coordinates.
typedef struct PadVariant PadVariant;
PadVariant *pad_variant_open(const char *path);
void pad_variant_close(PadVariant *slide);
int pad_variant_render(const PadVariant *slide, const float *rgb, const PadZoomRaw *raw,
                       int fullW, int fullH, int x, int y, int w, int h, int dstW, int dstH,
                       const double *controls, uint32_t seed, int filter, int lightbox,
                       uint64_t cancelToken, uint16_t *outRGBA);
int pad_variant_render_scan(const PadVariant *slide, const float *rgb, const PadZoomRaw *raw,
                            int fullW, int fullH, int x, int y, int w, int h, int dstW, int dstH,
                            const double *controls, uint32_t seed, int filter, int lightbox,
                            const float *scan_params28, uint64_t cancelToken, uint16_t *outRGBA);
int pad_variant_render_pregamut(const PadVariant *slide, const float *rgb, int w, int h,
                                const double *controls, uint32_t seed, int filter, int lightbox,
                                float *pregamut_srgb);
int pad_zoom_open(const char *path, int daylightGate, uint64_t cancelToken,
                  PadZoomRaw **out, int *width, int *height, double *anchor, double *sceneWB);
int pad_zoom_open_profile(const char *path, int daylightGate, uint64_t cancelToken,
                          PadZoomRaw **out, int *width, int *height, double *anchor, double *sceneWB,
                          const double *curve, int curveCount);
int pad_zoom_open_profile_15d(const char *path, int daylightGate, uint64_t cancelToken,
                              PadZoomRaw **out, int *width, int *height, double *anchor, double *sceneWB,
                              const double *curve, int curveCount, const char *highlightPack);
int pad_zoom_open_highlight(const char *path, int daylightGate, int highlightRecovery, uint64_t cancelToken,
                            PadZoomRaw **out, int *width, int *height, double *anchor, double *sceneWB,
                            const double *curve, int curveCount, const char *highlightPack);
// The bayerChromaClean parameter on all RAW entry points is versioned.
// 0 bypasses cleanup, 1 replays chroma-only cleanup, 2 is adaptive RAW denoising.
int pad_zoom_open_fidelity(const char *path, int daylightGate, int highlightRecovery, int bayerChromaClean, uint64_t cancelToken,
                           PadZoomRaw **out, int *width, int *height, double *anchor, double *sceneWB,
                           const double *curve, int curveCount, const char *highlightPack);
int pad_zoom_open_color(const char *path, int daylightGate, int highlightRecovery, int bayerChromaClean,
                        int rawBradford, float lensShading, uint64_t cancelToken,
                        PadZoomRaw **out, int *width, int *height, double *anchor, double *sceneWB,
                        const double *curve, int curveCount, const char *highlightPack);
// Returns 1 on success, PAD_RAW_MEMORY for pressure, 0 otherwise. Close on failure.
int pad_zoom_copy(const PadZoomRaw *raw, int x, int y, int w, int h, float *dst);
void pad_zoom_close(PadZoomRaw *raw);
// Returns 1 on success, 2 if cancelled, PAD_RAW_MEMORY for pressure, 0 on other failures.
int pad_gpu_render_subregion(const float *rgb, const PadZoomRaw *raw,
                             int fullW, int fullH, uint64_t sourceToken,
                             int x0, int y0, int regionW, int regionH, int dstW, int dstH,
                             void *stock, uint64_t stockToken, const double *controls, uint32_t seed, int filter,
                             uint64_t cancelToken, uint16_t *outRGBA);
int pad_gpu_render_subregion_scan(const float *rgb, const PadZoomRaw *raw,
                                  int fullW, int fullH, uint64_t sourceToken,
                                  int x0, int y0, int regionW, int regionH, int dstW, int dstH,
                                  void *stock, uint64_t stockToken, const double *controls, uint32_t seed, int filter,
                                  const float *scan_params28, uint64_t cancelToken, uint16_t *outRGBA);
int pad_cpu_render_subregion_scan(const float *rgb, const PadZoomRaw *raw,
                                  int fullW, int fullH,
                                  int x0, int y0, int regionW, int regionH, int dstW, int dstH,
                                  void *stock, const double *controls, uint32_t seed, int filter,
                                  const float *scan_params28, uint64_t cancelToken, uint16_t *outRGBA);
void pad_gpu_trim(void);
uint64_t pad_gpu_zoom_scratch_bytes(void);
uint64_t pad_zoom_begin(int pane);
void pad_zoom_cancel_token(uint64_t token);
uint64_t pad_zoom_cancel_begin(void);
void pad_zoom_cancel(void);
int pad_zoom_is_cancelled(uint64_t token);
uint64_t pad_available_memory(void);
// Boxes are normalized x, y, width, height, confidence. count = -1 for a user ROI.
// result = four deltas, gain, risk, source (scene / user / faces), status.
int pad_meter(void *stock, const float *rgb, int w, int h, const char *intent, int locks,
              const double *manual, const double *boxes, int count, int limited,
              double *result, char *reason, int capacity);
int pad_face_input(const float *src,int n,uint8_t *out);
int fc_tiff(const char *path, int edge, float **out, int *w, int *h, int *nw, int *nh, double *peak);
void fc_tiff_free(float *data);
void pad_sdr(const uint16_t *rgba, int pixels, float *rgb);
void pad_encode(const float *linear, int pixels, uint16_t *rgba);
// Zero on success. A zero preview edge always requests native resolution.
enum { PAD_RAW_LIMIT = -200001, PAD_RAW_CANCELLED = -200002, PAD_RAW_MEMORY = -200003 };
void pad_framing(const char *path, int *data);
int pad_camera_metadata(const char *path, char *camera, int capacity, double *dngEV);
const char *pad_raw_error(int code);
int pad_raw(const char *path, int previewEdge, float **out, int *width, int *height,
            int *nativeWidth, int *nativeHeight, double *anchor);
int pad_raw_mode(const char *path, int previewEdge, int oneLight, float **out, int *width, int *height,
                 int *nativeWidth, int *nativeHeight, double *anchor);
int pad_raw_timed(const char *path, int previewEdge, int daylightGate, float **out, int *width, int *height,
                  int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB);
int pad_raw_timed_profile(const char *path, int previewEdge, int daylightGate, float **out, int *width, int *height,
                          int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB,
                          const double *curve, int curveCount);
int pad_raw_timed_profile_15d(const char *path, int previewEdge, int daylightGate, float **out, int *width, int *height,
                              int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB,
                              const double *curve, int curveCount, const char *highlightPack);
int pad_raw_timed_highlight(const char *path, int previewEdge, int daylightGate, int highlightRecovery,
                            float **out, int *width, int *height,
                            int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB,
                            const double *curve, int curveCount, const char *highlightPack);
int pad_raw_timed_fidelity(const char *path, int previewEdge, int daylightGate, int highlightRecovery, int bayerChromaClean,
                           float **out, int *width, int *height,
                           int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB,
                           const double *curve, int curveCount, const char *highlightPack);
int pad_raw_timed_color(const char *path, int previewEdge, int daylightGate, int highlightRecovery, int bayerChromaClean,
                        int rawBradford, float lensShading,
                        float **out, int *width, int *height,
                        int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB,
                        const double *curve, int curveCount, const char *highlightPack);
int pad_raw_region(const char *path, int daylightGate, int cropX, int cropY, int cropW, int cropH,
                   uint64_t cancelToken, float **out, int *width, int *height,
                   int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB);
int pad_raw_region_profile(const char *path, int daylightGate, int cropX, int cropY, int cropW, int cropH,
                           uint64_t cancelToken, float **out, int *width, int *height,
                           int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB,
                           const double *curve, int curveCount);
int pad_raw_region_fidelity(const char *path, int daylightGate, int highlightRecovery, int bayerChromaClean,
                            int cropX, int cropY, int cropW, int cropH,
                            uint64_t cancelToken, float **out, int *width, int *height,
                            int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB,
                            const double *curve, int curveCount);
int pad_raw_region_color(const char *path, int daylightGate, int highlightRecovery, int bayerChromaClean,
                         int rawBradford, float lensShading,
                         int cropX, int cropY, int cropW, int cropH,
                         uint64_t cancelToken, float **out, int *width, int *height,
                         int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB,
                         const double *curve, int curveCount);
void pad_release(float *rgb);
void pad_scale(const float *src, int w, int h, float *dst, int width, int height);
void pad_frame_source_bounds(int srcW, int srcH, const double *crop4,
                             int rotate, int flipH, int flipV, double angle,
                             int regionX, int regionY, int regionW, int regionH,
                             int *outX, int *outY, int *outW, int *outH);
void pad_frame_geometry_f32(const float *src, int tileW, int tileH, int tileOriginX, int tileOriginY,
                            int srcW, int srcH, const double *crop4,
                            int rotate, int flipH, int flipV, double angle,
                            int regionX, int regionY, int regionW, int regionH,
                            float *dst);
void pad_frame_geometry_u16(const uint16_t *src, int tileW, int tileH, int tileOriginX, int tileOriginY,
                            int srcW, int srcH, const double *crop4,
                            int rotate, int flipH, int flipV, double angle,
                            int regionX, int regionY, int regionW, int regionH,
                            uint16_t *dst);
#ifdef __cplusplus
}
#endif
