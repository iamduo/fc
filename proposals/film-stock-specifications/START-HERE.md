# Review request · Film Computer stock specifications

Please review [the proposal](Proposal.md) as an independent imaging engineer and format designer. Our goal is a small, open specification that lets a developer build a compatible engine from the published rules and data. Film Computer supplies the reference behavior. Decide whether portability or programmability justifies adding anything to the existing format.

**Read the proposal first.** Assess the [four chapters and two data files](Slide-1/README.md) before consulting the optional examples. If you need application code to settle a rule, identify the missing sentence and draft it. All material for the core review is in this packet.

### Challenge the design

1. Could two reasonable implementations follow the same words and produce different dye values? Give the smallest input that exposes the ambiguity.
2. Does the [sample manifest](Manifest.example.json) preserve identity across a stock update, a change of renderer and a missing version? What could we remove?
3. What can a recipient recover from [a developed slide](Gray-Red.fcslide) after deleting the original, stock and engine? Which fidelity claim would be misleading?
4. Can a simpler data field express the proposed green/blue interaction? Name a photographic behavior that would justify author-written code, or recommend stopping at data.
5. Is there a reason to choose Blood over the existing engines? Specify a fair trial, failure criteria and what you would defer.

### Requested reply

Give a short verdict and a five-row table. For each decision, mark **accept, revise or reject**, give the strongest reason and name the smallest change. Rank issues that could change old photographs ahead of convenience or naming. End with a concrete counterexample, one proposed test and a recommendation on what to freeze today. Separate results you reproduced from predictions.

This is a design review. Implementation and publication are outside the request. [Evidence and optional offline checks](Evidence.md) are included.
