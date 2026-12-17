// Made by assets/generate-pairing-icons.py from snakey-protocol's
// snakey/pair/icons (the person's own drawings). Do not edit.
package com.ariuan.snake.ui

/** The 64 icons in the order of the pairing handshake: the number both sides show is the index. */
val PAIRING_ICONS: List<PairingIcon> = listOf(
    PairingIcon(
        "Fork",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M16 2C23 2 24 7 29 13Q34 21 20 24L12 24Q-2 21 3 13C8 7 9 2 16 2ZM7 12Q8 18 14 18Q13 12 7 12ZM25 12Q24 18 18 18Q19 12 25 12Z"),
            PairShape(PairPaint.EVEN_ODD, 0f, "M14 23L18 23L18 26L22 31L16 29L10 31L14 26Z"),
        ),
    ),
    PairingIcon(
        "Gaze",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 7Q14 8 14 21Q2 20 2 7ZM30 7Q18 8 18 21Q30 20 30 7ZM14 23L18 23L22 29L16 27L10 29Z"),
        ),
    ),
    PairingIcon(
        "Ouroboros",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M24 5C12 -4 2 6 2 16C2 35 30 35 30 16L29 9L24 15C24 27 8 27 8 16Q8 9 15 9L14 14Q14 16 17 15L24 11Q28 8 24 5ZM18 11Q23 10 22 6Q18 7 18 11Z"),
        ),
    ),
    PairingIcon(
        "Sidewinder",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 28Q2 22 9 22L18 22Q24 22 20 19L11 13C6 10 10 3 16 3L21 3Q27 3 30 11Q30 13 27 13L21 13Q17 13 14 12L24 17C31 21 27 28 21 28ZM20 6Q21 10 25 10Q24 6 20 6Z"),
        ),
    ),
    PairingIcon(
        "Slither",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M28 8Q30 12 26 12L20 12Q17 12 15 8C9 7 7 13 14 13L19 13C31 13 30 30 18 30Q9 30 3 23Q9 25 17 24C22 24 22 19 17 19L13 19C-1 19 1 2 14 2L19 2Q25 2 28 8ZM19 5Q20 9 24 9Q23 5 19 5Z"),
        ),
    ),
    PairingIcon(
        "Gateway",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 3L13 3L13 9L8 9L8 23L13 23L13 29L2 29ZM30 3L19 3L19 9L24 9L24 23L19 23L19 29L30 29ZM8 14L15 14L15 10L22 16L15 22L15 18L8 18Z"),
        ),
    ),
    PairingIcon(
        "Key",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M1 12C1 17.523 5.477 22 11 22C16.523 22 21 17.523 21 12C21 6.477 16.523 2 11 2C5.477 2 1 6.477 1 12ZM6.5 11C6.5 12.933 8.067 14.5 10 14.5C11.933 14.5 13.5 12.933 13.5 11C13.5 9.067 11.933 7.5 10 7.5C8.067 7.5 6.5 9.067 6.5 11Z"),
            PairShape(PairPaint.EVEN_ODD, 0f, "M15 20L20 15L31 26L31 30L25 30L25 27L21 27L21 24L19 24Z"),
        ),
    ),
    PairingIcon(
        "Masked",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M1 9Q16 4 31 9L29 20Q25 29 16 21Q7 29 3 20ZM7 12Q8 18 14 18Q13 12 7 12ZM25 12Q24 18 18 18Q19 12 25 12Z"),
        ),
    ),
    PairingIcon(
        "Private Route",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M16 1L29 6L29 14Q29 25 16 31Q3 25 3 14L3 6ZM10 21L10 15Q10 10 16 10L19 10L19 7L25 12L19 17L19 14L16 14Q14 14 14 16L14 21Z"),
        ),
    ),
    PairingIcon(
        "Relay",
        listOf(
            PairShape(PairPaint.STROKE, 4f, "M7 23L23 23C29 23 29 16 23 16L9 16C3 16 3 9 9 9L25 9"),
            PairShape(PairPaint.NON_ZERO, 0f, "M12 23C12 25.761 9.761 28 7 28C4.239 28 2 25.761 2 23C2 20.239 4.239 18 7 18C9.761 18 12 20.239 12 23Z"),
            PairShape(PairPaint.NON_ZERO, 0f, "M30 9C30 11.761 27.761 14 25 14C22.239 14 20 11.761 20 9C20 6.239 22.239 4 25 4C27.761 4 30 6.239 30 9Z"),
        ),
    ),
    PairingIcon(
        "Bore",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M9 3L23 3C34 3 34 29 23 29L9 29C-2 29 -2 3 9 3ZM9 8C4 8 4 24 9 24C14 24 14 8 9 8ZM15 7Q20 16 15 25L19 25Q24 16 19 7Z"),
        ),
    ),
    PairingIcon(
        "Depth",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 28L2 16C2 -2 30 -2 30 16L30 28L24 28L24 16C24 5 8 5 8 16L8 28Z"),
            PairShape(PairPaint.EVEN_ODD, 0f, "M11 28L11 17C11 10 21 10 21 17L21 28Z"),
        ),
    ),
    PairingIcon(
        "Passage",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M1 28L9 9L16 3L23 9L31 28L22 28L22 21C22 13 10 13 10 21L10 28Z"),
        ),
    ),
    PairingIcon(
        "Portal",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 28L2 16C2 -2 30 -2 30 16L30 28L24 28L24 16C24 5 8 5 8 16L8 28Z"),
            PairShape(PairPaint.EVEN_ODD, 0f, "M10 28L15 15L17 15L22 28Z"),
        ),
    ),
    PairingIcon(
        "Through",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 16C2 23.732 8.268 30 16 30C23.732 30 30 23.732 30 16C30 8.268 23.732 2 16 2C8.268 2 2 8.268 2 16ZM7 16C7 20.971 11.029 25 16 25C20.971 25 25 20.971 25 16C25 11.029 20.971 7 16 7C11.029 7 7 11.029 7 16Z"),
            PairShape(PairPaint.EVEN_ODD, 0f, "M3 14L15 14L15 10L22 16L15 22L15 18L3 18Z"),
        ),
    ),
    PairingIcon(
        "Exchange",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 6L20 6L20 1L30 9L20 17L20 12L2 12ZM30 26L12 26L12 31L2 23L12 15L12 20L30 20Z"),
        ),
    ),
    PairingIcon(
        "Link",
        listOf(
            PairShape(PairPaint.STROKE, 5f, "M14 8L15 7C23 -1 33 9 25 17L24 18M8 14L7 15C-1 23 9 33 17 25L18 24"),
            PairShape(PairPaint.STROKE, 4f, "M11 21L21 11"),
        ),
    ),
    PairingIcon(
        "Pair",
        listOf(
            PairShape(PairPaint.NON_ZERO, 0f, "M13 16C13 19.314 10.314 22 7 22C3.686 22 1 19.314 1 16C1 12.686 3.686 10 7 10C10.314 10 13 12.686 13 16Z"),
            PairShape(PairPaint.NON_ZERO, 0f, "M31 16C31 19.314 28.314 22 25 22C21.686 22 19 19.314 19 16C19 12.686 21.686 10 25 10C28.314 10 31 12.686 31 16Z"),
            PairShape(PairPaint.STROKE, 4f, "M8 16L24 16"),
        ),
    ),
    PairingIcon(
        "Plug",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M6 10L26 10L26 15Q26 23 19 24L19 30L13 30L13 24Q6 23 6 15ZM9 2L14 2L14 10L9 10ZM18 2L23 2L23 10L18 10Z"),
        ),
    ),
    PairingIcon(
        "Power",
        listOf(
            PairShape(PairPaint.STROKE, 4.5f, "M9 6C4.768 9.04 2.981 14.463 4.577 19.424C6.174 24.384 10.789 27.747 16 27.747C21.211 27.747 25.826 24.384 27.423 19.424C29.019 14.463 27.232 9.04 23 6M16 3L16 15"),
        ),
    ),
    PairingIcon(
        "Branches",
        listOf(
            PairShape(PairPaint.STROKE, 3f, "M16 6L16 24M5 24L5 15L27 15L27 24"),
            PairShape(PairPaint.NON_ZERO, 0f, "M20 6C20 8.209 18.209 10 16 10C13.791 10 12 8.209 12 6C12 3.791 13.791 2 16 2C18.209 2 20 3.791 20 6Z"),
            PairShape(PairPaint.NON_ZERO, 0f, "M9 25C9 27.209 7.209 29 5 29C2.791 29 1 27.209 1 25C1 22.791 2.791 21 5 21C7.209 21 9 22.791 9 25Z"),
            PairShape(PairPaint.NON_ZERO, 0f, "M20 25C20 27.209 18.209 29 16 29C13.791 29 12 27.209 12 25C12 22.791 13.791 21 16 21C18.209 21 20 22.791 20 25Z"),
            PairShape(PairPaint.NON_ZERO, 0f, "M31 25C31 27.209 29.209 29 27 29C24.791 29 23 27.209 23 25C23 22.791 24.791 21 27 21C29.209 21 31 22.791 31 25Z"),
        ),
    ),
    PairingIcon(
        "Globe",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 16C2 23.732 8.268 30 16 30C23.732 30 30 23.732 30 16C30 8.268 23.732 2 16 2C8.268 2 2 8.268 2 16ZM6 16C6 21.523 10.477 26 16 26C21.523 26 26 21.523 26 16C26 10.477 21.523 6 16 6C10.477 6 6 10.477 6 16Z"),
            PairShape(PairPaint.STROKE, 3f, "M4 16L28 16M16 4Q6 16 16 28Q26 16 16 4Z"),
        ),
    ),
    PairingIcon(
        "Hub",
        listOf(
            PairShape(PairPaint.STROKE, 3.5f, "M6 6L26 26M6 26L26 6"),
            PairShape(PairPaint.NON_ZERO, 0f, "M10 6C10 8.209 8.209 10 6 10C3.791 10 2 8.209 2 6C2 3.791 3.791 2 6 2C8.209 2 10 3.791 10 6Z"),
            PairShape(PairPaint.NON_ZERO, 0f, "M10 26C10 28.209 8.209 30 6 30C3.791 30 2 28.209 2 26C2 23.791 3.791 22 6 22C8.209 22 10 23.791 10 26Z"),
            PairShape(PairPaint.NON_ZERO, 0f, "M30 6C30 8.209 28.209 10 26 10C23.791 10 22 8.209 22 6C22 3.791 23.791 2 26 2C28.209 2 30 3.791 30 6Z"),
            PairShape(PairPaint.NON_ZERO, 0f, "M30 26C30 28.209 28.209 30 26 30C23.791 30 22 28.209 22 26C22 23.791 23.791 22 26 22C28.209 22 30 23.791 30 26Z"),
            PairShape(PairPaint.NON_ZERO, 0f, "M22 16C22 19.314 19.314 22 16 22C12.686 22 10 19.314 10 16C10 12.686 12.686 10 16 10C19.314 10 22 12.686 22 16Z"),
        ),
    ),
    PairingIcon(
        "Mesh",
        listOf(
            PairShape(PairPaint.STROKE, 3.5f, "M16 6L6 25L26 25Z"),
            PairShape(PairPaint.NON_ZERO, 0f, "M21 6C21 8.761 18.761 11 16 11C13.239 11 11 8.761 11 6C11 3.239 13.239 1 16 1C18.761 1 21 3.239 21 6Z"),
            PairShape(PairPaint.NON_ZERO, 0f, "M11 25C11 27.761 8.761 30 6 30C3.239 30 1 27.761 1 25C1 22.239 3.239 20 6 20C8.761 20 11 22.239 11 25Z"),
            PairShape(PairPaint.NON_ZERO, 0f, "M31 25C31 27.761 28.761 30 26 30C23.239 30 21 27.761 21 25C21 22.239 23.239 20 26 20C28.761 20 31 22.239 31 25Z"),
        ),
    ),
    PairingIcon(
        "Signal",
        listOf(
            PairShape(PairPaint.STROKE, 4.5f, "M3 10Q16 0 29 10M8 17Q16 10 24 17"),
            PairShape(PairPaint.NON_ZERO, 0f, "M20 24C20 26.209 18.209 28 16 28C13.791 28 12 26.209 12 24C12 21.791 13.791 20 16 20C18.209 20 20 21.791 20 24Z"),
        ),
    ),
    PairingIcon(
        "Fingerprint",
        listOf(
            PairShape(PairPaint.STROKE, 3.5f, "M3 15C3 -1 29 -1 29 15L29 20M6 24Q9 21 9 16C9 7 23 7 23 16Q23 23 20 28M16 16Q16 24 12 29"),
        ),
    ),
    PairingIcon(
        "Guardian",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M16 1L29 6L29 14Q29 25 16 31Q3 25 3 14L3 6ZM7 12Q8 18 14 18Q13 12 7 12ZM25 12Q24 18 18 18Q19 12 25 12Z"),
        ),
    ),
    PairingIcon(
        "Lock",
        listOf(
            PairShape(PairPaint.STROKE, 4.5f, "M9 15L9 10C9 1 23 1 23 10L23 15"),
            PairShape(PairPaint.EVEN_ODD, 0f, "M4 16Q4 13 7 13L25 13Q28 13 28 16L28 27Q28 30 25 30L7 30Q4 30 4 27ZM14 26L14 23C12.745 22.126 12.203 20.539 12.661 19.08C13.119 17.621 14.471 16.628 16 16.628C17.529 16.628 18.881 17.621 19.339 19.08C19.797 20.539 19.255 22.126 18 23L18 26Z"),
        ),
    ),
    PairingIcon(
        "Vault",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 7Q2 3 6 3L26 3Q30 3 30 7L30 25Q30 29 26 29L6 29Q2 29 2 25ZM8 16C8 20.418 11.582 24 16 24C20.418 24 24 20.418 24 16C24 11.582 20.418 8 16 8C11.582 8 8 11.582 8 16Z"),
            PairShape(PairPaint.NON_ZERO, 0f, "M20 16C20 18.209 18.209 20 16 20C13.791 20 12 18.209 12 16C12 13.791 13.791 12 16 12C18.209 12 20 13.791 20 16Z"),
        ),
    ),
    PairingIcon(
        "Verified",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M16 1L29 6L29 14Q29 25 16 31Q3 25 3 14L3 6ZM8 16L11 13L15 17L22 9L25 12L15 23Z"),
        ),
    ),
    PairingIcon(
        "Chip",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M5 5L27 5L27 27L5 27ZM11 11L21 11L21 21L11 21Z"),
            PairShape(PairPaint.STROKE, 4f, "M11 3L11 6M21 3L21 6M11 26L11 29M21 26L21 29M3 11L6 11M3 21L6 21M26 11L29 11M26 21L29 21"),
        ),
    ),
    PairingIcon(
        "Desktop",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 4L30 4L30 23L2 23ZM6 8L6 19L26 19L26 8Z"),
            PairShape(PairPaint.EVEN_ODD, 0f, "M13 22L19 22L19 26L24 26L24 29L8 29L8 26L13 26Z"),
        ),
    ),
    PairingIcon(
        "Dish",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M5 4L28 27Q17 33 8 24Q0 16 5 4Z"),
            PairShape(PairPaint.STROKE, 4f, "M15 18L24 9M10 22L6 29L17 29"),
            PairShape(PairPaint.NON_ZERO, 0f, "M28 8C28 10.209 26.209 12 24 12C21.791 12 20 10.209 20 8C20 5.791 21.791 4 24 4C26.209 4 28 5.791 28 8Z"),
        ),
    ),
    PairingIcon(
        "Headphones",
        listOf(
            PairShape(PairPaint.STROKE, 4f, "M4 22L4 16C4 0 28 0 28 16L28 22"),
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 16L11 16L11 28L7 28Q2 28 2 23ZM30 16L21 16L21 28L25 28Q30 28 30 23Z"),
        ),
    ),
    PairingIcon(
        "Phone",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M10 1L22 1Q26 1 26 5L26 27Q26 31 22 31L10 31Q6 31 6 27L6 5Q6 1 10 1ZM10 6L22 6L22 22L10 22ZM14.1 26.5C14.1 27.179 14.462 27.806 15.05 28.145C15.638 28.485 16.362 28.485 16.95 28.145C17.538 27.806 17.9 27.179 17.9 26.5C17.9 25.451 17.049 24.6 16 24.6C14.951 24.6 14.1 25.451 14.1 26.5Z"),
        ),
    ),
    PairingIcon(
        "Router",
        listOf(
            PairShape(PairPaint.STROKE, 4f, "M6 5L6 18M26 5L26 18"),
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 16L30 16L30 28L2 28ZM6 22C6 23.105 6.895 24 8 24C9.105 24 10 23.105 10 22C10 20.895 9.105 20 8 20C6.895 20 6 20.895 6 22ZM13 22C13 23.105 13.895 24 15 24C16.105 24 17 23.105 17 22C17 20.895 16.105 20 15 20C13.895 20 13 20.895 13 22Z"),
        ),
    ),
    PairingIcon(
        "Server",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M3 2L29 2L29 9L3 9ZM21 5.5C21 6.605 21.895 7.5 23 7.5C24.105 7.5 25 6.605 25 5.5C25 4.395 24.105 3.5 23 3.5C21.895 3.5 21 4.395 21 5.5ZM3 12.5L29 12.5L29 19.5L3 19.5ZM21 16C21 17.105 21.895 18 23 18C24.105 18 25 17.105 25 16C25 14.895 24.105 14 23 14C21.895 14 21 14.895 21 16ZM3 23L29 23L29 30L3 30ZM21 26.5C21 27.605 21.895 28.5 23 28.5C24.105 28.5 25 27.605 25 26.5C25 25.395 24.105 24.5 23 24.5C21.895 24.5 21 25.395 21 26.5Z"),
        ),
    ),
    PairingIcon(
        "Tower",
        listOf(
            PairShape(PairPaint.STROKE, 3.5f, "M6 4Q0 11 6 18M26 4Q32 11 26 18"),
            PairShape(PairPaint.NON_ZERO, 0f, "M21 11C21 13.761 18.761 16 16 16C13.239 16 11 13.761 11 11C11 8.239 13.239 6 16 6C18.761 6 21 8.239 21 11Z"),
            PairShape(PairPaint.EVEN_ODD, 0f, "M14 13L18 13L24 30L8 30Z"),
        ),
    ),
    PairingIcon(
        "Anchor",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M10 7C10 10.314 12.686 13 16 13C19.314 13 22 10.314 22 7C22 3.686 19.314 1 16 1C12.686 1 10 3.686 10 7ZM13.5 7C13.5 8.381 14.619 9.5 16 9.5C17.381 9.5 18.5 8.381 18.5 7C18.5 5.619 17.381 4.5 16 4.5C14.619 4.5 13.5 5.619 13.5 7Z"),
            PairShape(PairPaint.STROKE, 4f, "M16 11L16 28M4 20Q16 37 28 20"),
            PairShape(PairPaint.EVEN_ODD, 0f, "M1 16L10 19L3 25ZM31 16L22 19L29 25Z"),
        ),
    ),
    PairingIcon(
        "Bridge",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M1 17L31 17L31 22L1 22Z"),
            PairShape(PairPaint.EVEN_ODD, 0f, "M5 4L10 4L10 29L5 29ZM22 4L27 4L27 29L22 29Z"),
            PairShape(PairPaint.STROKE, 3f, "M2 14L7 6Q16 19 25 6L30 14"),
        ),
    ),
    PairingIcon(
        "Compass",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M16 0L20 12L32 16L20 20L16 32L12 20L0 16L12 12ZM13 16C13 17.657 14.343 19 16 19C17.657 19 19 17.657 19 16C19 14.343 17.657 13 16 13C14.343 13 13 14.343 13 16Z"),
        ),
    ),
    PairingIcon(
        "Flag",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M4 2L8 2L8 4Q13 0 19 4Q24 7 29 3L29 18Q24 22 18 19Q13 16 8 20L8 30L4 30Z"),
        ),
    ),
    PairingIcon(
        "Home",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M1 15L16 2L31 15L27 15L27 29L19 29L19 19L13 19L13 29L5 29L5 15Z"),
        ),
    ),
    PairingIcon(
        "Pin",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M16 31C11 25 4 19 4 13C4 6.373 9.373 1 16 1C22.627 1 28 6.373 28 13C28 19 21 25 16 31ZM11 13C11 15.761 13.239 18 16 18C18.761 18 21 15.761 21 13C21 10.239 18.761 8 16 8C13.239 8 11 10.239 11 13Z"),
        ),
    ),
    PairingIcon(
        "Send",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M1 13L31 2L22 30L15 21L24 9L11 18Z"),
        ),
    ),
    PairingIcon(
        "Signpost",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M14 1L18 1L18 4L26 4L31 9L26 14L18 14L18 17L28 17L28 26L18 26L18 31L14 31L14 26L6 26L1 21.5L6 17L14 17L14 14L4 14L4 4L14 4Z"),
        ),
    ),
    PairingIcon(
        "Bars",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M3 19L9 19L9 29L3 29ZM13 11L19 11L19 29L13 29ZM23 3L29 3L29 29L23 29Z"),
        ),
    ),
    PairingIcon(
        "Bell",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 25L6 19L6 13Q6 6 13 4Q16 -2 19 4Q26 6 26 13L26 19L30 25ZM11 27L21 27Q16 35 11 27Z"),
        ),
    ),
    PairingIcon(
        "Bolt",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M15 1L27 1L18 13L28 13L8 31L13 19L4 19Z"),
        ),
    ),
    PairingIcon(
        "Clock",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 16C2 23.732 8.268 30 16 30C23.732 30 30 23.732 30 16C30 8.268 23.732 2 16 2C8.268 2 2 8.268 2 16ZM14 6L18 6L18 15L24 19L22 22L14 17Z"),
        ),
    ),
    PairingIcon(
        "Gauge",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 26L2 18C2 10.268 8.268 4 16 4C23.732 4 30 10.268 30 18L30 26L25 26L25 18C25 13.029 20.971 9 16 9C11.029 9 7 13.029 7 18L7 26Z"),
            PairShape(PairPaint.NON_ZERO, 0f, "M19 22C19 24.209 17.209 26 15 26C12.791 26 11 24.209 11 22C11 19.791 12.791 18 15 18C17.209 18 19 19.791 19 22Z"),
            PairShape(PairPaint.EVEN_ODD, 0f, "M12 21L23 13L18 24Z"),
        ),
    ),
    PairingIcon(
        "Hourglass",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M5 2L27 2L27 7L20 16L27 25L27 30L5 30L5 25L12 16L5 7ZM11 7L21 7L16 13Z"),
        ),
    ),
    PairingIcon(
        "Pulse",
        listOf(
            PairShape(PairPaint.STROKE, 4f, "M2 17L8 17L13 4L19 28L24 14L27 17L30 17"),
        ),
    ),
    PairingIcon(
        "Rocket",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M9 15Q14 2 30 2Q30 18 17 23L9 15ZM17.5 11C17.5 12.933 19.067 14.5 21 14.5C22.933 14.5 24.5 12.933 24.5 11C24.5 9.067 22.933 7.5 21 7.5C19.067 7.5 17.5 9.067 17.5 11Z"),
            PairShape(PairPaint.EVEN_ODD, 0f, "M12 11L7 11L1 19L10 18ZM21 20L21 25L13 31L14 22ZM3 29Q4 21 10 22Q11 28 3 29Z"),
        ),
    ),
    PairingIcon(
        "Cloud",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M8 26C-1 26 -2 13 7 12C9 1 24 2 26 13C33 14 33 26 25 26Z"),
        ),
    ),
    PairingIcon(
        "Database",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M4 7C4 0 28 0 28 7C28 14 4 14 4 7ZM4 12Q16 18 28 12L28 18Q16 25 4 18ZM4 21Q16 27 28 21L28 27Q16 34 4 27Z"),
        ),
    ),
    PairingIcon(
        "File",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M5 2L19 2L27 10L27 30L5 30ZM17 5L17 12L24 12ZM10 16L22 16L22 19L10 19ZM10 23L19 23L19 26L10 26Z"),
        ),
    ),
    PairingIcon(
        "Folder",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 5L13 5L17 9L30 9L30 27L2 27ZM6 13L26 13L26 16L6 16Z"),
        ),
    ),
    PairingIcon(
        "Packet",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M3 9L16 2L29 9L16 16ZM2 12L14 19L14 31L2 24ZM30 12L18 19L18 31L30 24Z"),
        ),
    ),
    PairingIcon(
        "Terminal",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M1 4L31 4L31 28L1 28ZM5 11L8 8L16 16L8 24L5 21L10 16ZM17 20L26 20L26 24L17 24Z"),
        ),
    ),
    PairingIcon(
        "Eye",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M1 16Q16 -6 31 16Q16 38 1 16ZM9 16C9 19.866 12.134 23 16 23C19.866 23 23 19.866 23 16C23 12.134 19.866 9 16 9C12.134 9 9 12.134 9 16Z"),
            PairShape(PairPaint.NON_ZERO, 0f, "M19.5 16C19.5 17.933 17.933 19.5 16 19.5C14.067 19.5 12.5 17.933 12.5 16C12.5 14.067 14.067 12.5 16 12.5C17.933 12.5 19.5 14.067 19.5 16Z"),
        ),
    ),
    PairingIcon(
        "Firewall",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M2 4L14 4L14 10L2 10ZM18 4L30 4L30 10L18 10ZM2 13L8 13L8 19L2 19ZM11 13L21 13L21 19L11 19ZM24 13L30 13L30 19L24 19ZM2 22L14 22L14 28L2 28ZM18 22L30 22L30 28L18 28Z"),
        ),
    ),
    PairingIcon(
        "Umbrella",
        listOf(
            PairShape(PairPaint.EVEN_ODD, 0f, "M1 17Q3 3 16 3Q29 3 31 17Q26 13 21 17Q16 13 11 17Q6 13 1 17Z"),
            PairShape(PairPaint.STROKE, 4f, "M16 14L16 25C16 30 24 30 24 25"),
        ),
    ),
    PairingIcon(
        "User",
        listOf(
            PairShape(PairPaint.NON_ZERO, 0f, "M23 9C23 12.866 19.866 16 16 16C12.134 16 9 12.866 9 9C9 5.134 12.134 2 16 2C19.866 2 23 5.134 23 9Z"),
            PairShape(PairPaint.EVEN_ODD, 0f, "M3 29Q3 18 16 18Q29 18 29 29Z"),
        ),
    ),
)
