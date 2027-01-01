#pragma once

// Shared between the Objective-C++ command encoder and Metal. Use scalars
// here to avoid the different alignment of three-component vectors.
struct PrintParameters {
    int width, height, paper, grid;
    float shift[3], strength, film[3], support[3], matrix[9];
    float paperEV, grain;
    unsigned int originX, originY, fullWidth, keys[4];
    float common, independent;
    int useAsymDir, useTwoPopGrain;
    float dirK[9];
    unsigned int coarseKeys[4];
    float tpAmp[3], tpPLo[3], tpInvSpan[3];
    float tpShC, tpInC, tpPixRmsC, tpInvPixC, tpSkewMax;
    int outputSpace;
    float edrHeadroom;
    unsigned int fullHeight;
    int burnActive;
    float burn[10];
    float natParams[9];
};

struct OpticalPass {
    int radius, box, horizontal, blend;
    float weights[25][3], amount[3];
    int channel;
    int chunkLen;
};

struct GrainPass {
    int radius, horizontal, coarse;
};

struct ScanParameters {
    int active;
    float taps[25];
};

struct AcutancePass {
    float k[3], knee, invKnee;
};

struct GlassPass {
    float keep, sb, vg;
    int useExternalVg, vgW, vgH, originX, originY, fullW, fullH;
};
