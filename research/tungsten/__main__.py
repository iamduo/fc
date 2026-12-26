"""Render an 800T proof, reprint a negative or bracket its original layer exposure."""
import argparse
from pathlib import Path
from time import monotonic

from . import illumination, negative, proof


def main():
    p = argparse.ArgumentParser(description=__doc__)
    commands = p.add_subparsers(dest="action", required=True)
    for action in ("develop", "print", "bracket"):
        cmd = commands.add_parser(action)
        cmd.add_argument("source", type=Path, help="Photo" if action == "develop" else "Original proof JSON")
        cmd.add_argument("output", type=Path, help="Fresh output stem with no extension")
        cmd.add_argument("--timing", type=float, help="0 for a fixed one-light print, 0.4 default on RAW")
        if action == "print":
            cmd.add_argument("--enlarger", choices=("ideal", "8x"), help="Reprint R3/R4 or R6/R7 with either lens")
        else:
            cmd.add_argument("--ev", type=float, default=0., help="Additional stops at the film")
        if action == "develop":
            cmd.add_argument("--revision", type=int, choices=range(1, 9), default=6)
            cmd.add_argument("--edge", type=int, default=0, help="Limit the input long edge, 0 for native")
            cmd.add_argument("--archive", action="store_true", help="Keep both exposure and CMY arrays")
            cmd.add_argument("--sensor-noise", action="store_true",
                             help="Reduce sensor noise in a Bayer RAW before simulating the film")
            cmd.add_argument("--filter", choices=("85", "85B"))
            light = cmd.add_mutually_exclusive_group()
            light.add_argument("--lamp", help="Known single RAW illuminant, e.g. T3200, D65, FL11, LICA:LED")
            light.add_argument("--spectrum", type=Path, help="Measured RAW light, CSV with nm,power rows")
            cmd.add_argument("--neutral", nargs=4, type=int, metavar=("X", "Y", "WIDTH", "HEIGHT"),
                             help="Known neutral patch in the decoded RAW at --edge, with a specified lamp")
            cmd.add_argument("--seed", type=int, default=137)
            cmd.add_argument("--gate-mm", type=float, default=36.)
            for name in ("diffusion", "halation", "grain"):
                cmd.add_argument("--" + name, type=float, default=1.)
    args = p.parse_args()
    t = monotonic()
    if args.action == "develop":
        options = negative.Settings(gate_mm=args.gate_mm, grain=args.grain, halation=args.halation,
                                    diffusion=args.diffusion, filter_code=args.filter,
                                    ev=args.ev, seed=args.seed)
        timing = .4 if args.timing is None else args.timing
        result = proof.render(args.source, args.output, edge=args.edge, settings=options, timing=timing,
                              keep=args.archive, revision=args.revision, sensor_noise=args.sensor_noise,
                              adapter=illumination.adapter(args.revision, args.lamp, args.spectrum, args.neutral))
    else:
        result = proof.replay(args.source, args.output, timing=args.timing,
                              offset=getattr(args, "ev", None), enlarger=getattr(args, "enlarger", None))
    print(result["revision"], args.output.name, result["shape"], f"{monotonic()-t:.1f}s", flush=True)


if __name__ == "__main__":
    main()
