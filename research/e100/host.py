"""Expected offline renderer fingerprints after merging into the application.

All R1–R17 hashes include the RAW reader's source, even for shared RGB input.
R10B also hashes the complete recipe and crop modules. Preserve the archived
fingerprints at 4a46a4a and pin the new host separately. These pairs only
check research provenance. They never authorize replay of a different recipe.
"""

HOST_AT_560F258 = {
    # ektachrome100-independent-r1
    "665566fe2bb4fbaff17167a50be8bf2070453765d6f7fdfcb45ef3f77265e0cd":
        "ecba962962c46abcb5acd621716e9aab7ffd94ffa29e9035ff0d582e42350d6d",
    # ektachrome100-independent-r2
    "3797acafae0450b9136ede5fa8a87f6cbf5f31bd8e5713cf61d9e9c236e79260":
        "1420c6c373e520c5ed6315b51c625b0e483a2fdee97f39e4fc4a17281aa1760c",
    # ektachrome100-independent-r3
    "face6769ab62c0d5354c97ef94c2e8db0730518aca57319a792b1e805ea29653":
        "ff96b0b2a19409e80dcdc880a5a399d1563181e9ef8f1efb771b0d5c3d028420",
    # ektachrome100-independent-r4
    "7243b1ecf949328b400ff02e1e17a1419e1cc62b13cdd6ce9fe33a4113c575dd":
        "a1a939af678258f7d024ae14113ac3250c42c01d5977e6c14a69e7b1c9d295af",
    # ektachrome100-independent-r5
    "867bc70279b2439ba4334a7713c725d73fcb5dbdb3ffa88363dffa2fcb007bbe":
        "62a70cfa1c11be6210ae56bac4a4f7a6d9cf6a18b75811fe3e555f2a07bdef21",
    # ektachrome100-independent-r6
    "66c8bcc58553a6480e79fea87feb5ec1185c547ba68782bc700c4efcc0e511ee":
        "bae7d8d60429270f1be1d3ff1f92482faab091c02db7c91bf43b88b3829b2832",
    # ektachrome100-independent-r7
    "b19d3c34bac287da2f6242573e79b0526d24782c90476452843879bcf3bea44b":
        "6446eb066b7066047608ac531c4205985151f6907b52eece44fcb6323519aace",
    # ektachrome100-independent-r8
    "44a200b8f5cf90be67f63b9091a56295e588a14d65781cd29c224a0a71f0098b":
        "b3fe42e10711a2b573c617776070576a192e44ca51d8e609860ea74d75cd7714",
    # ektachrome100-independent-r9
    "58d30d4915db7cac1e4034975cba9a180275d98b7a33058956dc780f8a3cb567":
        "087fcc5a52402f6d9b28e16bd324f77668ad8e771e395f6c8f0bd8b9d8b42491",
    # ektachrome100-independent-r10a
    "7d4fca946ef9025585882c61893b847ded4f1b87ee850378c993561760e14fe2":
        "8dd1ed88bd360f69e52acb56ad22304f893401cfe494d057d6c7e42ffe9767e7",
    # ektachrome100-independent-r10b
    "f0bbd2177f7397a15f37048a7138bd7c68df40e4d31a230022bba3df81ded386":
        "61ddd0876d2d14df07938e087a9c314bff812c5fa763d6d6e4dad1328c1f119b",
    # ektachrome100-independent-r11
    "a7cb788b6e30679214ee9c6176fb022ae7cc160cf1c2f4b355a4baed863b4972":
        "cfd2ad1f4da2da5416d4967b446e799b36d38143a258063275f3e7be15c95599",
    # ektachrome100-independent-r12
    "47054515827aa5b0814408ab11670b2e3334d1efac438b7a1e57352d2ffa6c42":
        "e71e6100316fe45d68a77791f6a1a34f90146ad14b0f0edabb9141efea89367f",
    # ektachrome100-independent-r13
    "c89172aa3e0285ed1a8db79d172de4115d3c8ea79cf6c29630e0291b693bc939":
        "4d2bf61a8c745acfb647098a885f0abcf2405aa0f19e0dce3765fa8b0560de60",
    # ektachrome100-independent-r14
    "d86de2133f41f1f32b06c1b1432c52739206e54afda748d6bd72761b30f2ec89":
        "ead4a5b3df1b7f0f15dad413c8610a355de8c12e34c11b04c0749383b01e4301",
    # ektachrome100-independent-r15
    "4e91629413ef8494d02bada9d61e96c86c87c4ebeecc46862ab0e0fb80543099":
        "97da3ded81ff58b053056be730520ba2aba2850fbe7a151a8d695664766a2d61",
    # ektachrome100-independent-r16
    "69a1f032d43492d857b4c833e7f8e95879ba114ededd3263496795970e13fa0a":
        "7d98aa299fd695710ac4dc0d8d7a6e3b44c0465e7fb578eb148a7be67a3071f7",
    # ektachrome100-independent-r17
    "d69fcbc72bc91d706fb54b254e3d5d7dd1a216328ce65131e6f53b0ca978a34e":
        "3cf91c9428923a7f599514f8b24daddd7331d2149ae3d0ed311a628519f9c79c",
}

# The R1 identity includes all of photo.py. Only that source changed among
# its hashed inputs. Compared with 560f258 using the original input settings,
# the synthetic Bayer decode and 24 renders (RGB and Bayer, three camera
# paths, two observers, grain on/off) were bit-identical. Other research
# revisions retain their original pins pending their own input checks.
HOST = {
    **HOST_AT_560F258,
    "665566fe2bb4fbaff17167a50be8bf2070453765d6f7fdfcb45ef3f77265e0cd":
        "96076f776bff79e36eb6abca4ee2a84d97a30cc32e85bc33bc79058a45dd5561",
}
