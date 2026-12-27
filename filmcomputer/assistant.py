"""Bounded, stock-aware test strips. The assistant returns settings, never replacement pixels."""
from __future__ import annotations
from dataclasses import dataclass
from functools import lru_cache
import numpy as np

from . import catalog as _catalog, fast_ops as _fast_ops, material as _material, papers as _papers, spectra as _spectra
from .material import forward
from .scene import Scene, _chroma
from .types import Controls, FIELDS, STOCKS, NEGATIVES, SLIDES, INTENTS

VERSION = 'strips-3'
_LUMA = np.array([.2126729,.7151522,.0721750])
_ZERO = np.zeros(4)
_COMPONENTS = ('subject','headroom','color','regularization')


@dataclass(frozen=True)
class Recommendation:
    status: str
    reason: str
    delta: Controls
    gain: float
    risk: float
    diagnostics: dict

    @property
    def abstained(self):
        return self.status == 'abstain'

    def as_dict(self):
        return {'version': VERSION, 'status': self.status, 'abstained': self.abstained,
                'reason': self.reason, 'delta': self.delta.as_dict(),
                'gain': self.gain, 'risk': self.risk, **self.diagnostics}


def _sample(scene, mask, n):
    # Systematic stratified samples in incident-exposure order. Fixed sample
    # indices make the following rendered measurements locally differentiable.
    ind = np.flatnonzero(mask)
    ev = scene.ev.ravel()[ind]
    order = np.argsort(ev, kind='stable')
    ind = ind[order]
    cdf = np.cumsum(mask.ravel()[ind], dtype=np.float64)
    chosen = ind[np.searchsorted(cdf, cdf[-1]*(np.arange(n)+.5)/n)]
    return scene.proxy.reshape(-1,3)[chosen],scene.ev.ravel()[chosen]


def _bands(values):
    # Mean of quantile bins 10..30%, 40..60%, 70..90%. The samples have
    # already been sorted by SOURCE, never by the candidate print.
    n = len(values)//10
    return [float(values[i*n:(i+2)*n].mean()) for i in (1,4,7)]


def _ciel(y):
    return np.where(y>216/24389,116*np.cbrt(y)-16,(24389/27)*y)


def _below(value, goal):
    # C1 positive part, with a short 0.5 L* transition.
    d = max(0.,goal-value)
    return d*d if d<.5 else d-.25


def _visibility(lo,hi):
    return min(hi-lo,2.5)


@dataclass(frozen=True)
class Region:
    indices: slice
    limits: tuple[float,float]
    separation: float
    weight: float


class _Plan:
    """Frozen evidence, loss ranges and permissible actions, independent of proposals."""
    def __init__(self, scene, material, intent, semantics, locks, base, one_light=False, scene_wb=None, paper=None):
        self.base = base
        self.material = material
        self.one_light = bool(one_light)
        self.scene_wb = scene_wb
        self.paper = paper
        self.locks = tuple(locks)
        self.intent = intent
        self.faces = semantics and scene.source=='face'
        self.is_subject = scene.source=='user' or self.faces
        self.portrait = self.is_subject or intent=='portrait'
        self.source = scene.source if self.is_subject else 'scene'
        self.caution = ''
        color = scene.color
        color_ok = (color.confidence>.46 and not color.mixed and
                    .045<np.hypot(color.warmth,color.tint)<.35)
        self.cast = np.array([color.warmth,color.tint]) if color_ok else np.zeros(2)
        self.color_strength = color.confidence if color_ok else 0.
        flags = scene.flags
        if 'outside usable range' in flags:
            self.caution = 'The input has too little usable exposure information.'
        elif intent == 'auto' and not self.is_subject:
            if 'low contrast' in flags:
                self.caution = 'The tonal range is narrow. Keep the existing atmosphere.'
            elif 'possible high key' in flags:
                self.caution = 'The bright key may be intentional. Keep its placement.'
            elif 'possible silhouette' in flags:
                self.caution = 'The dark subject may be a silhouette. Keep its placement.'
            elif 'possible low key' in flags:
                self.caution = 'The deep shadows may be intentional. Keep the existing mood.'
            elif 'strong colored light or surface' in flags:
                self.caution = 'The color may come from the subject or the light. Keep the as-shot treatment.'
        if self.faces and intent=='auto' and 'possible silhouette' in flags:
            face_ev = _bands(_sample(scene,scene.subject_masks[0],40)[1])
            if face_ev[1] < -4. or face_ev[2]-face_ev[0] < .2:
                self.caution = 'The face has too little separation to rule out a silhouette.'
        # Automatic changes are additive to the current manual state. The
        # paper is not an available control on transparencies or neutral.
        self.bounds = np.array([1., .46 if material in NEGATIVES.values() else 0.,
                                .12 if color_ok else 0., .09 if color_ok else 0.])
        if material in SLIDES.values():
            self.bounds[0] = .72
        if self.caution or intent in ('low-key','high-key'):
            self.bounds *= .50
        for k in locks:
            self.bounds[FIELDS.index(k)] = 0.
        self.active = np.flatnonzero(self.bounds)
        self.limits = np.stack((-self.bounds,self.bounds))
        self.masks = []
        self.regions = []
        def append(mask, count):
            a,e = _sample(scene,mask,count)
            start = sum(len(m) for m in self.masks)
            self.masks.append(a)
            return slice(start,start+count), _bands(e)
        selected = scene.subject_masks if semantics or scene.source=='user' else (scene.center,)
        for mask in selected:
            sl, (dark,mid,light) = append(mask,50)
            # Preserve exposure differences between people. Locate a broad
            # acceptable interval from the *individual* incoming stop level.
            center = np.clip(49.5 + (8.5 if self.portrait else 9.)*mid, 11.,86.)
            center += {'portrait':2.,'low-key':-5.,'high-key':5.}.get(intent,0.)
            tolerance = 4. if self.portrait else 7.
            self.regions.append(Region(sl,(float(center-tolerance),float(center+tolerance)),
                                       _visibility(dark,light)*(8.5 if self.portrait else 6.),
                                       (1. if self.portrait else .72)/np.sqrt(len(selected))))
        self.tails = []
        for sign in (-1,1):
            # Reward only meaningful texture. A featureless lamp or intentional
            # black border must not dominate the requested exposure.
            zone = scene.ev*sign
            m = (zone > (1.55 if sign<0 else 1.15))*(zone<(5.8 if sign<0 else 4.0))*scene.detail
            mass = float(m.mean())
            if mass < .001:
                continue
            sl, (dark,mid,light) = append(m,50)
            shoulder = sign>0
            sep = _visibility(dark,light)*(6. if shoulder else 3.8)
            wt = min(1., np.sqrt(mass/.07))*(1. if shoulder else .68)
            if intent == 'low-key' and sign<0 or intent=='high-key' and sign>0:
                wt *= .22
            self.tails.append((sl,sign,float(sep),float(wt)))
        self.neutrals = append(scene.neutrals,30)[0] if color_ok else None
        self.points = np.concatenate(self.masks).astype(np.float64)
        self.seed = np.clip(-self.cast*.38,-self.bounds[2:],self.bounds[2:])

    def guard(self,before,after):
        for a,b in zip(before['subjects'],after['subjects']):
            if self.intent=='low-key' and b['L']>a['L']+1.:
                return 'Preserve the dark key.'
            if self.intent=='high-key' and b['L']<a['L']-1.:
                return 'Preserve the light key.'
        return _damage(before,after)

    def control(self, x):
        return self.base + Controls(*map(float,x))


@dataclass
class _Result:
    x: np.ndarray
    residuals: np.ndarray
    components: dict
    metrics: dict

    @property
    def loss(self):
        return float(self.residuals@self.residuals)


def _eval_curves(curves, x, lo, hi):
    xc = np.clip(x, lo, hi)
    out = np.empty_like(xc)
    for k, curve in enumerate(curves):
        xk = xc[:, k]
        knots = curve.x
        idx = np.clip(np.searchsorted(knots, xk, side='right') - 1, 0, len(knots) - 2)
        dx = xk - knots[idx]
        c = curve.c
        out[:, k] = ((c[0, idx] * dx + c[1, idx]) * dx + c[2, idx]) * dx + c[3, idx]
    return out


def _pack_layer(layer):
    n_knots = len(layer.curves[0].x)
    if any(len(c.x) != n_knots for c in layer.curves):
        return None
    knots = np.ascontiguousarray(np.stack([c.x for c in layer.curves], axis=0), dtype=np.float64)
    coeffs = np.ascontiguousarray(np.stack([c.c for c in layer.curves], axis=0), dtype=np.float64)
    dye = np.ascontiguousarray(layer.dye, dtype=np.float64)
    return knots, coeffs, n_knots, float(layer.lo), float(layer.hi), dye


@lru_cache(maxsize=64)
def _pack_process(material_name, one_light, scene_wb, paper):
    p = _catalog.balance_process(material_name, one_light=one_light, scene_wb=scene_wb, paper=paper)
    film_pack = _pack_layer(p.film)
    if film_pack is None:
        return None
    corr = np.ascontiguousarray(p.correction, dtype=np.float64) if p.correction is not None else np.zeros((3, 2), dtype=np.float64)
    view = np.ascontiguousarray(p.view, dtype=np.float64) if p.view is not None else np.zeros((1, 3), dtype=np.float64)
    scan_spec = _catalog.scan_spec(material_name, 'lab_scan_m') if _catalog.uses_scanner(material_name, paper) else None
    if p.paper is not None:
        lamp = np.ascontiguousarray(p.lamp, dtype=np.float64)
        filt = np.ascontiguousarray(p.filters, dtype=np.float64)
        paper_pack = None if scan_spec is not None else _pack_layer(p.paper)
        if scan_spec is None and paper_pack is None:
            return None
    else:
        lamp = filt = paper_pack = None
    scan_pack = None
    if scan_spec is not None:
        scan_pack = (
            np.ascontiguousarray(scan_spec.unmix, dtype=np.float64),
            np.ascontiguousarray(scan_spec.matrix, dtype=np.float64),
            float(scan_spec.strength),
            float(scan_spec.k_hill),
        )
    return (p, film_pack, corr, lamp, filt, paper_pack, view, scan_pack)


class _Objective:
    def __init__(self, plan, spectrum):
        self.plan = plan
        self.spectrum = spectrum
        self.reference_color = None
        self.start_separation = {}
        self.calls = 0
        self.cache = {}
        self._fast = forward is _material.forward
        self._cpp = None
        if self._fast:
            pts = np.maximum(np.asarray(plan.points, float), 0.)
            if not np.isfinite(pts).all():
                raise ValueError('non-finite input')
            self._points = pts
            if plan.material == 'neutral':
                self._process = None
            else:
                wb = None if plan.scene_wb is None else tuple(plan.scene_wb)
                packed = _pack_process(plan.material, plan.one_light, wb, plan.paper)
                p = packed[0] if packed is not None else _catalog.balance_process(
                    plan.material, one_light=plan.one_light, scene_wb=plan.scene_wb, paper=plan.paper)
                self._process = p
                self._scan_spec = _catalog.scan_spec(plan.material, 'lab_scan_m') if _catalog.uses_scanner(plan.material, plan.paper) else None
                exposed = _spectra.expose(pts, _catalog.table(plan.material, spectrum, False))
                log_x = np.log10(np.maximum(exposed / _material._MID, 1.e-12))
                diff = log_x - log_x.mean(axis=1, keepdims=True)
                self._base_h = np.ascontiguousarray(log_x + p.offsets + p.strength * .7 * np.tanh(diff / .7), dtype=np.float64)
                ops = _fast_ops.library()
                if ops is not None and packed is not None:
                    self._cpp = (ops, packed)
        self.baseline = self(_ZERO)

    def _eval_forward(self, controls):
        if not self._fast:
            return forward(self.plan.points, self.plan.material, controls, spectrum=self.spectrum)
        bias = np.array([controls.warmth, controls.tint], dtype=np.float64)
        if self._cpp is not None:
            ops, (p, fp, corr, lamp, filt, pp, view, sp) = self._cpp
            n_pts = self._base_h.shape[0]
            out = np.empty((n_pts, 3), dtype=np.float64)
            ops.fc_lab_eval_forward(
                self._base_h.ctypes.data, n_pts, fp[5].shape[1],
                float(controls.film_ev), float(controls.print_ev), bias.ctypes.data,
                1 if p.paper is not None else 0, 1 if sp is not None else 0,
                fp[0].ctypes.data, fp[1].ctypes.data, fp[2], fp[3], fp[4], fp[5].ctypes.data, corr.ctypes.data,
                lamp.ctypes.data if lamp is not None else 0,
                filt.ctypes.data if filt is not None else 0,
                pp[0].ctypes.data if pp is not None else 0,
                pp[1].ctypes.data if pp is not None else 0,
                pp[2] if pp is not None else 0,
                pp[3] if pp is not None else 0.0,
                pp[4] if pp is not None else 0.0,
                pp[5].ctypes.data if pp is not None else 0,
                view.ctypes.data,
                sp[0].ctypes.data if sp is not None else 0,
                sp[1].ctypes.data if sp is not None else 0,
                sp[2] if sp is not None else 0.0,
                sp[3] if sp is not None else 1.0,
                out.ctypes.data,
            )
            return out
        p = self._process
        if p is None:
            return _material._neutral(self._points, controls, bias)
        h = self._base_h + _material._LOG2 * controls.film_ev
        if not p.paper:
            h = h + p.correction @ bias
        d = _eval_curves(p.film.curves, h, p.film.lo, p.film.hi)
        if p.paper:
            lamp = p.lamp * 10.**(p.filters @ bias)[:, None]
            paper_x = _material._transmit(d, p.film.dye, lamp)
            pe = np.log10(np.maximum(paper_x, 1.e-15)) + _material._LOG2 * controls.print_ev
            if self._scan_spec is not None:
                return _material._gamut(_papers.scan_eval(pe, self._scan_spec))
            pd = _eval_curves(p.paper.curves, pe, p.paper.lo, p.paper.hi)
            return _material._gamut(_material._transmit(pd, p.paper.dye, p.view))
        return _material._gamut(_material._transmit(d, p.film.dye, p.view))

    def __call__(self, x):
        key = tuple(x)
        if key in self.cache:
            return self.cache[key]
        self.calls += 1
        plan = self.plan
        out = self._eval_forward(plan.control(x))
        if not np.isfinite(out).all():
            raise ValueError('Nonfinite pointwise renderer output')
        l = _ciel(out@_LUMA)
        subject,headroom,color = [],[],[]
        readings = {'subjects':[]}
        for r in plan.regions:
            lo,mid,hi = _bands(l[r.indices])
            readings['subjects'].append(dict(L=mid, separation=hi-lo))
            subject.extend([r.weight*_below(mid, r.limits[0])/6.,
                            r.weight*_below(-mid, -r.limits[1])/6.,
                            r.weight*_below(hi-lo, r.separation)/5.])
        for sl,sign,sep,w in plan.tails:
            lo,mid,hi = _bands(l[sl])
            if sign>0:
                # Protect textured whites without treating a specular as a target.
                headroom.append(w*_below(-hi,-95.5)/4.)
                readings['highlight'] = dict(L=hi,separation=hi-lo)
            else:
                headroom.append(w*_below(lo,5.5)/5.)
                readings['shadow'] = dict(L=lo,separation=hi-lo)
            # Protect the separation already present in THIS stock. Starting
            # from a sheet with a pronounced shoulder should not invite a
            # second shoulder. The independent hard guard still applies.
            initial = self.start_separation.setdefault(sign,hi-lo)
            headroom.append(w*_below(hi-lo,sep)/(4. if sign>0 else 4.5))
            headroom.append(_below(hi-lo, .82*initial)/1.7)
        if plan.neutrals is not None:
            chroma = _chroma(out[plan.neutrals]).mean(axis=0)
            if self.reference_color is None:
                # Limit adaptation to part of the inferred *incoming* cast.
                # The stock's own bias at the starting print is left in place.
                self.reference_color = chroma + plan.seed
            color.extend(plan.color_strength*(chroma-self.reference_color)/.17)
        # In the near-degenerate negative/print valley an unchanged exposure
        # wins exact ties. Filter shifts face a larger penalty per stop.
        penalty = x*np.array([.24,.50,1.25,1.5])
        terms = (subject,headroom,color,penalty)
        components = {k:float(np.dot(vals,vals)) for k,vals in zip(_COMPONENTS,terms)}
        result = _Result(x.copy(), np.concatenate(terms), components, readings)
        self.cache[key] = result
        return result


def _strips(plan):
    # A small deterministic cross-section through the 2D exposure valley.
    # The print displacement only seeds refinement. Actual printing always
    # goes through the selected material's full pointwise response.
    e,p = plan.bounds[:2]
    seeds = [_ZERO[2:]]
    if np.any(plan.seed):
        seeds.append(plan.seed)
    for bias in seeds:
        for f in ([-e,-e/2,0.,e/2,e] if e else [0.]):
            papers = [0.]
            if p:
                papers.extend(np.clip(.55*f + p*np.array([-.65,0.,.65]),-p,p))
            for v in papers:
                yield np.array([f,v,*bias])


def _refine(obj, start):
    """Damped Gauss-Newton with a bounded trust region and backtracking.

    Central differences measure the actual pointwise engine, with one-sided
    differences where the current solution sits on a bound.
    """
    plan = obj.plan
    best = start
    active = plan.active
    if best.loss < 1e-8 or not len(active):
        return best
    radius = plan.bounds[active]
    for _ in range(5):
        columns = []
        for i in active:
            xp,xm = best.x.copy(),best.x.copy()
            xp[i] = min(plan.bounds[i],xp[i]+.002)
            xm[i] = max(-plan.bounds[i],xm[i]-.002)
            columns.append((obj(xp).residuals-obj(xm).residuals)*plan.bounds[i]/(xp[i]-xm[i]))
        j = np.column_stack(columns)
        d = np.linalg.solve(j.T@j + .008*np.eye(len(active)), -j.T@best.residuals)
        d /= max(1.,np.max(np.abs(d))/.72)
        start_loss = best.loss
        for factor in (1.,.5,.25,.125):
            x = best.x.copy()
            x[active] += factor*radius*d
            test = obj(np.clip(x,*plan.limits))
            if test.loss < best.loss-1e-8 and not plan.guard(obj.baseline.metrics,test.metrics):
                best = test
                break
        if start_loss-best.loss < 1e-5:
            break
    return best


def _solve(plan,spectrum,method):
    obj = _Objective(plan,spectrum)
    seed = obj.baseline
    if method != 'gradient':
        for x in _strips(plan):
            test = obj(x)
            if test.loss < seed.loss and not plan.guard(obj.baseline.metrics,test.metrics):
                seed = test
    chosen = seed if method=='grid' else _refine(obj,seed)
    return obj,chosen


def _damage(before,after):
    # A brighter face cannot buy away large losses in textured whites.
    for zone in ('highlight','shadow'):
        if zone not in before:
            continue
        a,b = before[zone],after[zone]
        if b['separation'] < .67*a['separation'] and a['separation']-b['separation']>1.7:
            return f'The change would erase {zone} separation.'
        if zone=='highlight' and b['L']>98.7 and a['L']<96.:
            return 'Textured whites would move too close to the display limit.'
    for a,b in zip(before['subjects'],after['subjects']):
        if b['separation']<.70*a['separation'] and a['separation']-b['separation']>2.:
            return 'The change would reduce separation within the subject.'
    return ''


def _explain(plan,start,end):
    area = max(_COMPONENTS[:3],key=lambda k:start.components[k]-end.components[k])
    if area=='color':
        return 'Partial color balance supported by neutral areas and image edges.'
    if area=='subject':
        shift = end.metrics['subjects'][0]['L']-start.metrics['subjects'][0]['L']
        return ('Lift ' if shift>0 else 'Lower ') + {'face':'facial shadows','scene':'the midtones','user':'the selected area'}[plan.source] + ' while retaining tonal separation.'
    if 'highlight' in start.metrics and end.metrics['highlight']['L']<start.metrics['highlight']['L']:
        return 'Leave more room for texture in the highlights.'
    return 'Improve separation in textured shadows.'


def recommend(scene: Scene, material, *, intent='auto', locks=(), method='hybrid',
              semantics=True, uncertainty=True, stock_aware=True, base=Controls(), one_light=False, scene_wb=None, paper=None):
    """Propose a delta on top of manual settings. Refused edits return exactly zero."""
    if material not in STOCKS or method not in ('grid','gradient','hybrid') or intent not in INTENTS:
        raise ValueError('Unknown material, solver or intent')
    locks = tuple(locks)
    if set(locks)-set(FIELDS):
        raise ValueError('Unknown control lock')
    target = material if stock_aware else 'neutral'
    plan = _Plan(scene,target,intent,semantics,locks,base,one_light=one_light,scene_wb=scene_wb,paper=paper)
    audit = dict(material=material, evaluated_material=target, intent=intent, method=method,
                 semantics=bool(semantics), uncertainty=bool(uncertainty), stock_aware=bool(stock_aware),
                 locks=list(locks), subject_source=plan.source, samples=len(plan.points),
                 bounds=Controls(*plan.bounds).as_dict(), evaluations=0,
                 alternatives=[], proposed=Controls().as_dict())
    def decision(status,reason,delta=Controls(),gain=0.,risk=0.):
        return Recommendation(status,reason,delta,float(gain),float(risk),audit)
    if intent in ('preserve','silhouette'):
        return decision('hold','Preserve the manual settings.' if intent=='preserve' else 'Keep the intended silhouette.')
    if not len(plan.active):
        return decision('hold','No eligible control is unlocked.')
    obj,best = _solve(plan,0,method)
    start = obj.baseline
    gain = start.loss-best.loss
    proposed = Controls(*map(float,best.x))
    audit.update(evaluations=obj.calls, proposed=proposed.as_dict(),
                 baseline_loss=start.loss, candidate_loss=best.loss, before=start.metrics, after=best.metrics,
                 baseline_terms=start.components, candidate_terms=best.components)
    if plan.caution:
        return decision('abstain',plan.caution,gain=gain,risk=1.)
    if start.loss < .004 and gain < .004:
        return decision('hold','The current print is within its exposure and color ranges.',gain=gain)
    if gain < .018 or gain < .04*start.loss:
        return decision('abstain','No test strip improves enough on the current result.',gain=gain)
    damage = plan.guard(start.metrics,best.metrics)
    if damage:
        return decision('abstain',damage,gain=gain,risk=1.)
    risk = 0.
    if uncertainty and target!='neutral':
        # Compare decisions and test the actual primary proposal under each
        # alternate spectrum. Never mix, average or desaturate image pixels.
        ensemble = [(k,*_solve(plan,k,method)) for k in (1,2)]
        differences = [float(np.max(np.abs(alt.x-best.x)/np.array([.30,.18,.07,.055])))
                       for _,_,alt in ensemble]
        risk = max(differences)
        # A small shift can breach a hard texture guard on a second spectral
        # assumption. Back off in *control space* only when the decisions were
        # already close and the reduced edit passes every hard check.
        safe = False
        for fraction in ((1.,.875,.75,.5) if risk < 1. and method != 'grid' else (1.,)):
            trial = obj(best.x*fraction)
            if plan.guard(start.metrics,trial.metrics):
                continue
            candidate_gain = start.loss-trial.loss
            if candidate_gain < max(.018,.04*start.loss):
                continue
            safe = True
            observations = []
            for (k,other,alt),size in zip(ensemble,differences):
                transferred = other(trial.x)
                extra = other.baseline.loss-transferred.loss
                # An unchanged rendered acceptance margin is harmless on an
                # alternate prior. Test the photographic terms on transfer.
                visual_gain = extra + transferred.components['regularization']
                texture = plan.guard(other.baseline.metrics,transferred.metrics)
                if visual_gain < -1e-8 or texture:
                    safe = False
                observations.append(dict(spectrum=k,delta=Controls(*alt.x).as_dict(),
                                       transferred_gain=extra,photographic_gain=visual_gain,
                                       texture_warning=texture,relative_spread=size))
            if fraction==1.:
                audit['alternatives']=observations
            if safe:
                audit['alternatives']=observations
                if fraction != 1.:
                    audit['unconstrained']=proposed.as_dict()
                    best = trial
                    proposed = Controls(*map(float,best.x))
                    gain = candidate_gain
                    audit.update(proposed=proposed.as_dict(),candidate_loss=best.loss,
                                 after=best.metrics,candidate_terms=best.components)
                break
        if not safe:
            risk = max(risk,1.)
        audit['evaluations'] = obj.calls + sum(other.calls for _,other,_ in ensemble)
    # A negative and paper can trade large controls for almost the same
    # result. Always challenge a substantial compensating move with an
    # independently solved, fully guarded nominal-film alternative. This
    # also catches a local optimum where the simpler search wins outright.
    if plan.bounds[0] and plan.bounds[1]:
        compensating = (abs(best.x[0])>=.25 and abs(best.x[1])>=.10 and
                        best.x[0]*best.x[1]>0.)
        disputed = False
        if risk>=1.:
            span = np.array([alt.x-best.x for _,_,alt in ensemble])
            disputed = bool(np.max(np.abs(span[:,0]))>=.30 and
                            np.max(np.abs(.55*span[:,0]-span[:,1]))<.18 and
                            np.max(np.abs(span[:,2:]))<.055)
        if disputed or (risk<1. and compensating):
            fallback = recommend(scene,material,intent=intent,locks=locks+('film_ev',),
                                 method=method,semantics=semantics,uncertainty=uncertainty,
                                 stock_aware=stock_aware,base=base,one_light=one_light,scene_wb=scene_wb,paper=paper)
            audit['evaluations'] += fallback.diagnostics['evaluations']
            # Test equivalence on the actual two guarded prints, including
            # any back-off from spectral transfer. A matched lightness range
            # does not imply identical color. Prefer nominal dye formation
            # only for pure exposure proposals, never judge color by L*.
            tie = fallback.gain>=gain-1e-8
            label = 'unstable exposure trade' if disputed else 'nominal-film tie-break'
            if (fallback.status=='apply' and not disputed and not tie and
                    not any(proposed.vector()[2:]+fallback.delta.vector()[2:])):
                def lightness(delta):
                    rgb = _catalog.balance_forward(plan.points,target,plan.base+delta,one_light=plan.one_light,scene_wb=plan.scene_wb,paper=plan.paper) if forward is _material.forward else forward(plan.points,target,plan.base+delta)
                    return _ciel(rgb@_LUMA)
                drift = np.abs(lightness(fallback.delta)-lightness(proposed))
                audit['evaluations'] += 2
                tie = float(np.percentile(drift,95)) <= 1.
                if tie:
                    label = 'same tonal placement at nominal film exposure'
            if fallback.status=='apply' and (disputed or tie):
                details = dict(fallback.diagnostics,locks=list(locks),held=['film_ev'],
                               hold_reason=label,
                               full_proposal=proposed.as_dict(),full_spread=risk,full_gain=gain,
                               full_alternatives=audit['alternatives'],evaluations=audit['evaluations'])
                return Recommendation('apply','Hold film exposure. '+fallback.reason,
                                      fallback.delta,fallback.gain,fallback.risk,details)
    if risk>=1.:
        return decision('abstain','Plausible spectra disagree on the adjustment.',gain=gain,risk=risk)
    return decision('apply', _explain(plan,start,best),proposed,gain,risk)
