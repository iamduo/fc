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

struct ScanParameters {
    int active;
    float taps[25];
};
