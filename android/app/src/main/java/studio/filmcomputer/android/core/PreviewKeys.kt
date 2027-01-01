package studio.filmcomputer.android.core

import kotlin.math.abs

/**
 * Pure-Kotlin cache keys shared by DarkroomEngine, AppViewModel, and Finish UI
 * so cache invalidation invariants can be verified directly in JVM unit tests.
 */
data class MeterCacheKey(
    val frameId: String,
    val stockId: String,
    val paper: String?,
    val oneLight: Boolean,
    val daylightGate: Boolean,
    val highlightRecovery: Boolean,
    val bayerChromaClean: Boolean,
    val asymDir: Boolean,
    val virtualFingerprint: String?,
    val autoExposure: Boolean,
    val rawExposure: RAWExposure?,
    val cameraCurve: List<Double>?,
    val anchorBits: Long?,
    val intent: IntentMode,
    val subject: List<Double>?,
    val locked: Map<Control, Double>,
    val devProcess: DevProcessMode? = null,
    val sceneLight: SceneLightPrior? = null,
    val rawBradford: Boolean = false,
    val lensShadingMilli: Int = 0,
) {
    companion object {
        fun from(frame: Frame, edit: Edit, catalog: Catalog): MeterCacheKey? {
            if (!edit.assisted) return null
            val stock = catalog.stocks.getOrNull(edit.index) ?: return null
            if (stock.isDigital) return null
            val isRaw = frame.isRaw(catalog)
            val daylightGate = isRaw && (edit.oneLight || stock.usesLabTiming)
            val autoExp = isRaw && edit.autoExposure
            val anchor = edit.inputAnchor(frame, catalog)
            val locked = if (edit.pins.isEmpty()) emptyMap() else edit.pins.associateWith { edit.offset(it) }
            val validVirtual = edit.virtual?.takeIf { it.validFor(stock, catalog) }
            return MeterCacheKey(
                frameId = frame.id,
                stockId = stock.id,
                paper = stock.overridePaper(edit.paper, catalog),
                oneLight = isRaw && edit.oneLight,
                daylightGate = daylightGate,
                highlightRecovery = isRaw && edit.useHighlightRecovery(stock),
                bayerChromaClean = isRaw && edit.useBayerChromaClean(stock),
                asymDir = edit.useAsymmetricDir(stock),
                virtualFingerprint = validVirtual?.fingerprint,
                autoExposure = autoExp,
                rawExposure = if (isRaw && !autoExp) edit.rawExposure else null,
                cameraCurve = edit.cameraExposure(frame, catalog).curve,
                anchorBits = anchor?.let { java.lang.Double.doubleToLongBits(it) },
                intent = edit.intent,
                subject = edit.subject,
                locked = locked,
                devProcess = edit.devProcess,
                sceneLight = edit.sceneLight,
                rawBradford = isRaw && edit.rawBradford,
                lensShadingMilli = if (isRaw) kotlin.math.round(edit.lensShading.coerceIn(0.0, 1.0) * 1000.0).toInt() else 0,
            )
        }
    }
}

/**
 * Canonical cache key for the 5-frame Develop exposure/color test strip.
 * Strips the active axis manual value so sliding inside the current 5-stop window
 * performs zero strip re-renders while still refreshing when stops, another axis,
 * stock, filter, crop, or Lab Tech decision changes.
 */
data class DevelopStripKey(
    val frameId: String,
    val canonicalEdit: Edit,
    val axis: Control,
    val stops: List<Double>,
    val decision: Decision,
) {
    companion object {
        fun from(
            frameId: String,
            edit: Edit,
            axis: Control,
            stops: List<Double>,
            decision: Decision,
        ): DevelopStripKey = DevelopStripKey(
            frameId = frameId,
            canonicalEdit = edit.copy(manual = edit.manual - axis),
            axis = axis,
            stops = stops,
            decision = decision,
        )
    }
}

/**
 * Canonical cache key for the 5-frame Finish control strip.
 * Normalizes the active ScanControl to its reset value so adjusting within
 * the current 5-stop window never invalidates the 5 rendered strip tiles.
 */
data class ScanStripKey(
    val frameId: String,
    val canonicalDraft: Edit,
    val control: ScanControl,
    val stops: List<Double>,
    val decision: Decision,
) {
    companion object {
        fun from(
            frameId: String,
            draft: Edit,
            base: ScanFinish,
            control: ScanControl,
            stops: List<Double>,
            decision: Decision,
            applyFinish: (ScanFinish) -> Edit,
        ): ScanStripKey = ScanStripKey(
            frameId = frameId,
            canonicalDraft = applyFinish(base.with(control, control.resetValue)),
            control = control,
            stops = stops,
            decision = decision,
        )

        fun sameStop(a: Double, b: Double, fineStep: Double): Boolean = abs(a - b) < fineStep * 0.6
    }
}
