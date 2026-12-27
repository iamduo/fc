#pragma once

// Shared between the Objective-C++ command encoder and Metal. Use scalars
// here to avoid the different alignment of three-component vectors.
struct PrintParameters {
    int width, height, paper, grid;
    float shift[3], strength, film[3], support[3], matrix[9];
    float paperEV, grain;
    unsigned int originX, originY, fullWidth, keys[4];
    float common, independent;
};

struct OpticalPass {
    int radius, box, horizontal, blend;
    float weights[25][3], amount[3];
    int channel;
};

struct GrainPass {
    int radius, horizontal;
};

struct PadBoxPass {
    unsigned int w, h, radius, chunk;
    unsigned int channel;
    float invWidth;
    unsigned int _pad0, _pad1;
};

struct PadTransposePass {
    unsigned int srcW, srcH, blend, channel;
    float amount[4];
};

struct PadPyramidPass {
    unsigned int fullW, fullH, smallW, smallH;
    unsigned int blend, channel, _pad0, _pad1;
    float amount[4];
};

struct PadDownsamplePass {
    int tileW, tileH, left, top;
    int x0, y0, regionW, regionH;
    int dx0, dy0, tw, th, dstW, dstH;
    int sx0, sx1, sy0, sy1;
};
