# Intelligent development

The assistant proposes four numbers at most. It can change virtual film exposure, paper exposure and two color axes. The paper axis is unavailable for neutral, reversal and original positive materials. An explicit area takes priority over automatic detection. Supply a normalized rectangle in left, top, width, height order. Preserve and silhouette intent hold all four values. A control lock holds its manual value throughout the search.

## Reading a decision

| Outcome | Meaning |
|---|---|
| Apply | The candidate cleared the intervention margin and all active checks. |
| Hold | The current print is within the modeled acceptance ranges, or the photographer has protected the result. |
| Abstain | Intent, gain, separation or spectral stability is uncertain. The applied delta is exactly zero. |

The recipe stores the decision, reasons, evidence, and settings needed to render it without re-running detection. The resolved image uses the applied delta. A rejected candidate may still have a positive objective gain. That gain measures what was considered, so use the status and actual delta to determine whether anything changed.

## Scene analysis

The [scene pass](../filmcomputer/scene.py) makes a read-only proxy with a long edge of at most 224 pixels. It records exposure percentiles, local variation in log exposure, bright and dark areas, center weights, salience, possible scene keys, and a neutral-candidate mask. Candidate illumination evidence combines near-neutral chromaticity, a gray-edge estimate, agreement across sixteen spatial cells and agreement between light and dark regions. Significant conflict freezes filtration. There is no attempt to identify a unique illuminant from a colored object.

[Face localization](../filmcomputer/faces.py) first tries the local Vision helper when available. Its offline fallback uses the scikit-image frontal-face local binary pattern cascade. The fallback compares two brightness mappings and their mirrors. Each proposal keeps the strongest overlap from a given view. A larger neighboring proposal cannot suppress a smaller one until the local evidence has been checked. A second pass checks local structure and requires repeated localization under mirrored, scaled and tilted views. Structured backgrounds and isolated bright sources can mimic eyes. The verifier checks the spatial distribution of local contrast independently from the cascade. It uses no skin-color threshold or identity labels. Returned weights measure box agreement in this fallback and have no calibrated probability interpretation. The heuristic is conservative, especially for profile views, occlusion and small faces.

An earlier two-vote fallback reported 17 boxes on the 60 development images. Inspection showed repeated false positives on architecture, text and other patterned surfaces. The revised detector was designed with those failures visible. It used no image identifiers, per-photo exceptions or fitted weights from these photographs. This makes them development examples. The revised 960-pixel run found six plausible boxes on five development images. A second resolution of the backlit wedding detected one face where the first detected two. An independent assessment needs separate annotated positives and negatives across lighting, complexions, pose and subject scale. A missed face falls back to scene evidence. The photographer can select an area manually.

## Solving the selected material

1. Establish available controls and intent limits. Negative film permits a delta up to one stop of film and 0.46 stop of paper. Reversal permits 0.72 stop of film. The positive original and neutral paths permit one stop. The two color axes have limits of 0.12 and 0.09 stops. Low-key and high-key requests reduce the limits by half and protect the requested direction of lightness.
2. Sample the source pixels in exposure rank order. Each subject contributes 50 samples, each textured tail up to 50, and neutral evidence another 30 when eligible. Up to five faces are represented separately. The same sampled colors pass through each proposed film and finish. There is no optimization of masks, grain, dye curves or individual pixels.
3. Evaluate subject lightness and separation, textured shadow and highlight headroom, partial color adaptation and intervention size. The residuals use ranges and fixed incident regions. Each face gets its own interval derived from its starting exposure. Face detection does not supply a preferred skin tone. The gray-edge and neutral signals describe the wider scene and can themselves be wrong.
4. Test a compact exposure grid including the unchanged edit. A paper offset of about 0.55 stop per film stop seeds one grid axis. The actual renderer decides the result. Bounded damped Gauss–Newton refinement uses a numerical Jacobian of the residuals through the pointwise renderer and up to five iterations. Every accepted step must decrease the loss and pass the hard detail checks. Grid and gradient ablations use the same loss and limits.
5. Compare the candidate with unchanged controls. A gain must reach both 0.018 in the dimensionless objective and 4% of the initial loss. The guards reject loss of more than one third of textured tail separation when the difference exceeds 1.7 L* units. They also reject major subject separation loss and jumps from below L* 96 to above 98.7 in the textured white band. These are working research settings. They have no established equivalence to human preference.
6. For an eligible material edit, solve again under two additional spectrally distinct reconstructions. Measure the maximum change in proposed controls normalized by 0.30 film stops, 0.18 paper stops, and 0.07 and 0.055 stops of color. Also test the actual reference candidate against each alternative. A smaller intervention can be selected only if it passes the original checks. When solutions disagree along the nearly degenerate film and paper direction, the solver can lock film at the starting value and repeat the test with that axis removed. If disagreement remains, it abstains. No pixel blending takes place.
7. Large compensating changes in film and paper receive one additional check. Solve at the current film exposure, keeping every original lock and guard. Select this simpler alternative if it matches or improves the fully optimized gain within numerical precision. For two independently accepted, pure exposure proposals with zero color adjustment, also compare the rendered lightness of the metering samples. If their 95th percentile absolute L* difference is at most one unit, prefer the nominal film response. This is a tonal tie-break. Differences in dye formation can still change color. These checks catch some local optima in the joint solve without guaranteeing continuity for arbitrary input changes.

The reported risk is a diagnostic scale for these checks. An intent or hard constraint failure can set it to one, and spectral disagreement can exceed one. A value of zero may mean no spectral test was needed. This is unsuitable as a calibrated probability of photographic error.

## Reproduction

Run from the project root with the research environment available. The stability run expects an existing matching 60-photo evaluation and the cached 960-pixel inputs.

```sh
source env.sh
export FC_DETECTOR=cascade
"$PY" -m unittest discover -s tests -p 'test_assistant*.py'
"$PY" -m research.stability
```

[The stability diagnostic](stability.py) takes the 12 development originals also used for the print pilot. It perturbs the anchored scene by ±0.05 and ±0.10 stop and measures changes in decisions. It compares the adjusted and unadjusted renders using identical input samples, then separately includes the input shift. On applied decisions it also checks the same masks through the spatial renderer with two paired grain seeds. [The local JSON](../results/stability.json) contains the raw observations.

These checks measure implementation behavior. The photographs are development proxies, the guard thresholds remain heuristic, the renderer can still be physically wrong, and the spatial check covers the selected candidate at 960 pixels. A definitive evaluation needs independent photographer judgments, a comparison against human-selected test strips and full-resolution testing on held-out shoots.

## Observed stability in this edition

At 960 pixels, the nominal-film check removed a one-stop setting jump in the backlit wedding case under a −0.05 stop perturbation. The strongest remaining control change across all 24 small perturbations was 0.046 film stops and 0.019 paper stops. One intervention switched off. A second sweep tested twice that displacement.

| Test | Changed intervention | Changed subject source | Largest film / paper change | Largest per-image p95 absolute L* shift on identical input |
|---|---:|---:|---:|---:|
| ±0.05 stops | 1 of 24 | 0 of 24 | 0.046 / 0.019 stops | 1.71 |
| ±0.10 stops | 1 of 24 | 0 of 24 | 0.047 / 0.034 stops | 1.71 |

An earlier wider sweep produced a missed face and a one-stop film change. Rechecking neighboring detector proposals before suppression and comparing the final tonal placements removed both failures on these examples. The glass portrait still changed from a small automatic correction to zero under a positive perturbation. The same pilot images informed these revisions. A saved recipe retains its original decision, but stability across new shoots remains unproven.

Six of the twelve base photographs received a change. On their twelve paired spatial checks no hard detail guard fired. The largest absolute difference between predicted and measured primary-subject lightness shift was 0.144 L*. Changing the common grain seed changed that shift by at most 0.017 L*. Small deviations show the pointwise approximation transferred on this particular sample. They do not establish whether a photographer would accept the edit.
