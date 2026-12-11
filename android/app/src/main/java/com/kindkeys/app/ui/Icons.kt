package com.kindkeys.app.ui

import android.graphics.Path
import android.graphics.RectF

// Generated from Lucide (lucide-static 1.88.0, https://lucide.dev) by converting each SVG to absolute
// paths; do not edit by hand. Lucide's licence:
//
// ISC License
//
// Copyright (c) 2026 Lucide Icons and Contributors
//
// Permission to use, copy, modify, and/or distribute this software for any
// purpose with or without fee is hereby granted, provided that the above
// copyright notice and this permission notice appear in all copies.
//
// THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
// WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
// MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
// ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
// WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
// ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
// OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
//
// ---
//
// The following Lucide icons are derived from the Feather project:
//
// airplay, alert-circle, alert-octagon, alert-triangle, aperture, arrow-down-circle, arrow-down-left, arrow-down-right, arrow-down, arrow-left-circle, arrow-left, arrow-right-circle, arrow-right, arrow-up-circle, arrow-up-left, arrow-up-right, arrow-up, at-sign, calendar, cast, check, chevron-down, chevron-left, chevron-right, chevron-up, chevrons-down, chevrons-left, chevrons-right, chevrons-up, circle, clipboard, clock, code, columns, command, compass, corner-down-left, corner-down-right, corner-left-down, corner-left-up, corner-right-down, corner-right-up, corner-up-left, corner-up-right, crosshair, database, divide-circle, divide-square, dollar-sign, download, external-link, feather, frown, hash, headphones, help-circle, info, italic, key, layout, life-buoy, link-2, link, loader, lock, log-in, log-out, maximize, meh, minimize, minimize-2, minus-circle, minus-square, minus, monitor, moon, more-horizontal, more-vertical, move, music, navigation-2, navigation, octagon, pause-circle, percent, plus-circle, plus-square, plus, power, radio, rss, search, server, share, shopping-bag, sidebar, smartphone, smile, square, table-2, tablet, target, terminal, trash-2, trash, triangle, tv, type, upload, x-circle, x-octagon, x-square, x, zoom-in, zoom-out
//
// The MIT License (MIT) (for the icons listed above)
//
// Copyright (c) 2013-present Cole Bemis
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

/** Outline icons for ReThink on Android (SF Symbols may only be used on Apple's platforms). */
internal object Icons {
    private fun p(d: String) = Glyph.Shape(Glyph.parse(d))
    private fun o(cx: Float, cy: Float, r: Float) = Glyph.Shape(Path().apply { addCircle(cx, cy, r, Path.Direction.CW) })
    private fun ov(l: Float, t: Float, r: Float, b: Float) = Glyph.Shape(Path().apply { addOval(RectF(l, t, r, b), Path.Direction.CW) })
    private fun r(l: Float, t: Float, rt: Float, b: Float, rad: Float) =
        Glyph.Shape(Path().apply { addRoundRect(RectF(l, t, rt, b), rad, rad, Path.Direction.CW) })

    val SHAPES: Map<String, List<Glyph.Shape>> by lazy {
        mapOf(
            // circle
            "circle" to listOf(
                o(12f, 12f, 10f),
            ),
            // chevron-right
            "chevron.right" to listOf(
                p("M9,18 L15,12 L9,6"),
            ),
            // chevron-left
            "chevron.left" to listOf(
                p("M15,18 L9,12 L15,6"),
            ),
            // chevrons-up-down
            "chevron.updown" to listOf(
                p("M7,15 L12,20 L17,15"),
                p("M7,9 L12,4 L17,9"),
            ),
            // users
            "person.2" to listOf(
                p("M16,21 L16,19 C16,16.791,14.209,15,12,15 L6,15 C3.791,15,2,16.791,2,19 L2,21"),
                p("M16,3.128 C17.764,3.585,18.996,5.177,18.996,7 C18.996,8.823,17.764,10.415,16,10.872"),
                p("M22,21 L22,19 C21.999,17.177,20.765,15.586,19,15.13"),
                o(9f, 7f, 4f),
            ),
            // user
            "person" to listOf(
                p("M19,21 L19,19 C19,16.791,17.209,15,15,15 L9,15 C6.791,15,5,16.791,5,19 L5,21"),
                o(12f, 7f, 4f),
            ),
            // bell
            "bell" to listOf(
                p("M10.268,21 C10.625,21.619,11.286,22,12,22 C12.714,22,13.375,21.619,13.732,21"),
                p("M3.262,15.326 C2.995,15.619,2.926,16.041,3.086,16.403 C3.245,16.766,3.604,17,4,17 L20,17 C20.396,17,20.755,16.767,20.915,16.405 C21.075,16.042,21.006,15.62,20.74,15.327 C19.41,13.956,18,12.499,18,8 C18,4.686,15.314,2,12,2 C8.686,2,6,4.686,6,8 C6,12.499,4.589,13.956,3.262,15.326"),
            ),
            // settings
            "gear" to listOf(
                p("M9.671,4.136 C9.785,2.935,10.794,2.017,12,2.017 C13.207,2.017,14.216,2.935,14.33,4.136 C14.397,4.896,14.831,5.575,15.491,5.957 C16.152,6.338,16.957,6.373,17.649,6.051 C18.745,5.553,20.04,5.969,20.643,7.011 C21.245,8.054,20.958,9.383,19.979,10.084 C19.355,10.522,18.983,11.237,18.983,11.999 C18.983,12.762,19.355,13.477,19.979,13.915 C20.958,14.616,21.245,15.945,20.643,16.988 C20.04,18.03,18.745,18.446,17.649,17.948 C16.957,17.626,16.152,17.661,15.491,18.042 C14.831,18.424,14.397,19.103,14.33,19.863 C14.216,21.064,13.207,21.982,12.001,21.982 C10.794,21.982,9.785,21.064,9.671,19.863 C9.604,19.103,9.17,18.423,8.509,18.042 C7.848,17.66,7.043,17.625,6.351,17.948 C5.255,18.446,3.96,18.03,3.357,16.988 C2.755,15.945,3.042,14.616,4.021,13.915 C4.645,13.477,5.017,12.762,5.017,11.999 C5.017,11.237,4.645,10.522,4.021,10.084 C3.044,9.383,2.757,8.054,3.359,7.013 C3.961,5.971,5.254,5.555,6.35,6.051 C7.042,6.373,7.847,6.338,8.508,5.957 C9.168,5.575,9.602,4.896,9.669,4.136"),
                o(12f, 12f, 3f),
            ),
            // triangle-alert
            "exclamationmark.triangle" to listOf(
                p("M21.73,18 L13.73,4 C13.375,3.373,12.71,2.986,11.99,2.986 C11.27,2.986,10.605,3.373,10.25,4 L2.25,18 C1.891,18.622,1.893,19.388,2.254,20.008 C2.616,20.628,3.282,21.006,4,21 L20,21 C20.714,20.999,21.374,20.618,21.731,19.999 C22.087,19.38,22.087,18.618,21.73,18"),
                p("M12,9 L12,13"),
                p("M12,17 L12.01,17"),
            ),
            // heart
            "heart" to listOf(
                p("M2,9.5 C2,7.222,3.404,5.18,5.532,4.364 C7.659,3.549,10.068,4.13,11.591,5.824 C11.697,5.937,11.845,6.001,12,6.001 C12.155,6.001,12.303,5.937,12.409,5.824 C13.927,4.118,16.343,3.53,18.475,4.347 C20.607,5.165,22.011,7.217,22,9.5 C22,11.79,20.5,13.5,19,15 L13.508,20.313 C13.131,20.746,12.586,20.996,12.012,21 C11.438,21.003,10.89,20.76,10.508,20.332 L5,15 C3.5,13.5,2,11.8,2,9.5"),
            ),
            // hourglass
            "hourglass" to listOf(
                p("M5,22 L19,22"),
                p("M5,2 L19,2"),
                p("M17,22 L17,17.828 C17,17.298,16.789,16.789,16.414,16.414 L12,12 L7.586,16.414 C7.211,16.789,7,17.298,7,17.828 L7,22"),
                p("M7,2 L7,6.172 C7,6.702,7.211,7.211,7.586,7.586 L12,12 L16.414,7.586 C16.789,7.211,17,6.702,17,6.172 L17,2"),
            ),
            // moon
            "moon" to listOf(
                p("M20.985,12.486 C20.724,17.323,16.68,21.086,11.837,20.999 C6.993,20.913,3.087,17.007,3,12.163 C2.912,7.32,6.675,3.276,11.512,3.014 C11.917,2.992,12.129,3.474,11.914,3.817 C10.433,6.186,10.784,9.264,12.759,11.24 C14.735,13.215,17.813,13.566,20.182,12.085 C20.526,11.87,21.007,12.081,20.985,12.486"),
            ),
            // book-open
            "book" to listOf(
                p("M12,5 L12,21"),
                p("M20.001,19 C21.105,18.999,22,18.104,22,17 L22,5 C22,3.896,21.105,3.001,20.001,3 L16,3.002 C14.427,3.002,12.945,3.742,12,5 C11.056,3.741,9.574,3,8,3 L4,3 C2.895,3,2,3.895,2,5 L2,17 C2,18.104,2.895,18.999,3.999,19 L8,19 C9.574,19,11.056,19.741,12,21 C12.944,19.741,14.426,19,16,19 Z"),
            ),
            // layout-grid
            "square.grid" to listOf(
                r(3f, 3f, 10f, 10f, 1f),
                r(14f, 3f, 21f, 10f, 1f),
                r(14f, 14f, 21f, 21f, 1f),
                r(3f, 14f, 10f, 21f, 1f),
            ),
            // globe
            "globe" to listOf(
                o(12f, 12f, 10f),
                p("M12,2 C6.667,7.6,6.667,16.4,12,22 C17.333,16.4,17.333,7.6,12,2"),
                p("M2,12 L22,12"),
            ),
            // keyboard
            "keyboard" to listOf(
                p("M10,8 L10.01,8"),
                p("M12,12 L12.01,12"),
                p("M14,8 L14.01,8"),
                p("M16,12 L16.01,12"),
                p("M18,8 L18.01,8"),
                p("M6,8 L6.01,8"),
                p("M7,16 L17,16"),
                p("M8,12 L8.01,12"),
                r(2f, 4f, 22f, 20f, 2f),
            ),
            // navigation
            "location" to listOf(
                p("M10.03,15.76 C9.727,14.923,9.067,14.263,8.23,13.96 L2.52,11.88 C2.183,11.695,1.983,11.332,2.004,10.949 C2.025,10.565,2.265,10.227,2.62,10.08 L19.62,3.08 C19.991,2.931,20.416,3.018,20.699,3.301 C20.982,3.584,21.069,4.009,20.92,4.38 L13.92,21.38 C13.761,21.759,13.387,22.002,12.976,21.993 C12.566,21.984,12.202,21.725,12.06,21.34 Z"),
            ),
            // smartphone
            "iphone" to listOf(
                r(6f, 2f, 18f, 22f, 2f),
                p("M12,18 L12.01,18"),
            ),
            // lock
            "lock" to listOf(
                r(3f, 11f, 21f, 22f, 2f),
                p("M7,11 L7,7 C7,4.239,9.239,2,12,2 C14.761,2,17,4.239,17,7 L17,11"),
            ),
            // volume-2
            "speaker.wave" to listOf(
                p("M11,4.702 C11,4.417,10.828,4.161,10.565,4.052 C10.301,3.943,9.999,4.003,9.797,4.204 L6.413,7.587 C6.149,7.852,5.79,8.001,5.416,8 L3,8 C2.448,8,2,8.448,2,9 L2,15 C2,15.552,2.448,16,3,16 L5.416,16 C5.79,15.999,6.149,16.148,6.413,16.413 L9.796,19.797 C9.998,19.999,10.301,20.06,10.565,19.95 C10.829,19.841,11,19.583,11,19.298 Z"),
                p("M16,9 C17.333,10.778,17.333,13.222,16,15"),
                p("M19.364,18.364 C21.052,16.676,22,14.387,22,12 C22,9.613,21.052,7.324,19.364,5.636"),
            ),
            // check
            "checkmark" to listOf(
                p("M20,6 L9,17 L4,12"),
            ),
            // plus
            "plus" to listOf(
                p("M5,12 L19,12"),
                p("M12,5 L12,19"),
            ),
            // message-square
            "bubble" to listOf(
                p("M22,17 C22,18.105,21.105,19,20,19 L6.828,19 C6.298,19,5.789,19.211,5.414,19.586 L3.212,21.788 C3.009,21.991,2.704,22.052,2.438,21.942 C2.173,21.832,2,21.573,2,21.286 L2,5 C2,3.895,2.895,3,4,3 L20,3 C21.105,3,22,3.895,22,5 Z"),
            ),
            // qr-code
            "qrcode" to listOf(
                r(3f, 3f, 8f, 8f, 1f),
                r(16f, 3f, 21f, 8f, 1f),
                r(3f, 16f, 8f, 21f, 1f),
                p("M21,16 L18,16 C16.895,16,16,16.895,16,18 L16,21"),
                p("M21,21 L21,21.01"),
                p("M12,7 L12,10 C12,11.105,11.105,12,10,12 L7,12"),
                p("M3,12 L3.01,12"),
                p("M12,3 L12.01,3"),
                p("M12,16 L12,16.01"),
                p("M16,12 L17,12"),
                p("M21,12 L21,12.01"),
                p("M12,21 L12,20"),
            ),
            // clock
            "clock" to listOf(
                o(12f, 12f, 10f),
                p("M12,6 L12,12 L16,14"),
            ),
            // trash-2
            "trash" to listOf(
                p("M10,11 L10,17"),
                p("M14,11 L14,17"),
                p("M19,6 L19,20 C19,21.105,18.105,22,17,22 L7,22 C5.895,22,5,21.105,5,20 L5,6"),
                p("M3,6 L21,6"),
                p("M8,6 L8,4 C8,2.895,8.895,2,10,2 L14,2 C15.105,2,16,2.895,16,4 L16,6"),
            ),
            // x
            "xmark" to listOf(
                p("M18,6 L6,18"),
                p("M6,6 L18,18"),
            ),
            // key-round
            "key" to listOf(
                p("M2.586,17.414 C2.211,17.789,2,18.298,2,18.828 L2,21 C2,21.552,2.448,22,3,22 L6,22 C6.552,22,7,21.552,7,21 L7,20 C7,19.448,7.448,19,8,19 L9,19 C9.552,19,10,18.552,10,18 L10,17 C10,16.448,10.448,16,11,16 L11.172,16 C11.702,16,12.211,15.789,12.586,15.414 L13.4,14.6 C16.262,15.597,19.434,14.484,21.044,11.916 C22.655,9.349,22.278,6.009,20.134,3.866 C17.991,1.722,14.651,1.345,12.084,2.956 C9.516,4.566,8.403,7.738,9.4,10.6 Z"),
                o(16.5f, 7.5f, 0.5f),
            ),
            // mail
            "envelope" to listOf(
                p("M22,7 L13.009,12.727 C12.388,13.088,11.621,13.088,11,12.727 L2,7"),
                r(2f, 4f, 22f, 20f, 2f),
            ),
            // shield
            "shield" to listOf(
                p("M20,13 C20,18,16.5,20.5,12.34,21.95 C12.122,22.024,11.886,22.02,11.67,21.94 C7.5,20.5,4,18,4,13 L4,6 C4,5.448,4.448,5,5,5 C7,5,9.5,3.8,11.24,2.28 C11.678,1.906,12.322,1.906,12.76,2.28 C14.51,3.81,17,5,19,5 C19.552,5,20,5.448,20,6 Z"),
            ),
            // server
            "server" to listOf(
                r(2f, 2f, 22f, 10f, 2f),
                r(2f, 14f, 22f, 22f, 2f),
                p("M6,6 L6.01,6"),
                p("M6,18 L6.01,18"),
            ),
            // camera
            "camera" to listOf(
                p("M13.997,4 C14.732,4,15.408,4.403,15.757,5.05 L16.243,5.95 C16.592,6.597,17.268,7,18.003,7 L20,7 C21.105,7,22,7.895,22,9 L22,18 C22,19.105,21.105,20,20,20 L4,20 C2.895,20,2,19.105,2,18 L2,9 C2,7.895,2.895,7,4,7 L5.997,7 C6.731,7,7.406,6.598,7.756,5.952 L8.245,5.048 C8.595,4.402,9.27,4,10.004,4 Z"),
                o(12f, 13f, 3f),
            ),
            // hash
            "number" to listOf(
                p("M4,9 L20,9"),
                p("M4,15 L20,15"),
                p("M10,3 L8,21"),
                p("M16,3 L14,21"),
            ),
            // hand
            "hand" to listOf(
                p("M18,11 L18,6 C18,4.895,17.105,4,16,4 C14.895,4,14,4.895,14,6"),
                p("M14,10 L14,4 C14,2.895,13.105,2,12,2 C10.895,2,10,2.895,10,4 L10,6"),
                p("M10,10.5 L10,6 C10,4.895,9.105,4,8,4 C6.895,4,6,4.895,6,6 L6,14"),
                p("M18,8 C18,6.895,18.895,6,20,6 C21.105,6,22,6.895,22,8 L22,14 C22,18.418,18.418,22,14,22 L12,22 C9.2,22,7.5,21.14,6.01,19.66 L2.41,16.06 C1.695,15.269,1.727,14.056,2.483,13.303 C3.238,12.55,4.451,12.523,5.24,13.24 L7,15"),
            ),
            // battery
            "battery" to listOf(
                p("M22,14 L22,10"),
                r(2f, 6f, 18f, 18f, 2f),
            ),
            // map-pin
            "mappin" to listOf(
                p("M20,10 C20,14.993,14.461,20.193,12.601,21.799 C12.245,22.067,11.755,22.067,11.399,21.799 C9.539,20.193,4,14.993,4,10 C4,5.582,7.582,2,12,2 C16.418,2,20,5.582,20,10"),
                o(12f, 10f, 3f),
            ),
            // graduation-cap
            "graduationcap" to listOf(
                p("M21.42,10.922 C21.786,10.761,22.02,10.397,22.016,9.997 C22.012,9.597,21.77,9.238,21.401,9.084 L12.83,5.18 C12.303,4.94,11.697,4.94,11.17,5.18 L2.6,9.08 C2.236,9.239,2.001,9.599,2.001,9.996 C2.001,10.393,2.236,10.753,2.6,10.912 L11.17,14.82 C11.697,15.06,12.303,15.06,12.83,14.82 Z"),
                p("M22,10 L22,16"),
                p("M6,12.5 L6,16 C6,17.657,8.686,19,12,19 C15.314,19,18,17.657,18,16 L18,12.5"),
            ),
            // eye
            "eye" to listOf(
                p("M2.062,12.348 C1.979,12.123,1.979,11.877,2.062,11.652 C3.722,7.627,7.646,5.001,12,5.001 C16.354,5.001,20.278,7.627,21.938,11.652 C22.021,11.877,22.021,12.123,21.938,12.348 C20.278,16.373,16.354,18.999,12,18.999 C7.646,18.999,3.722,16.373,2.062,12.348"),
                o(12f, 12f, 3f),
            ),
            // log-out
            "signout" to listOf(
                p("M16,17 L21,12 L16,7"),
                p("M21,12 L9,12"),
                p("M9,21 L5,21 C3.895,21,3,20.105,3,19 L3,5 C3,3.895,3.895,3,5,3 L9,3"),
            ),
            // shield-check
            "checkmark.shield" to listOf(
                p("M20,13 C20,18,16.5,20.5,12.34,21.95 C12.122,22.024,11.886,22.02,11.67,21.94 C7.5,20.5,4,18,4,13 L4,6 C4,5.448,4.448,5,5,5 C7,5,9.5,3.8,11.24,2.28 C11.678,1.906,12.322,1.906,12.76,2.28 C14.51,3.81,17,5,19,5 C19.552,5,20,5.448,20,6 Z"),
                p("M9,12 L11,14 L15,10"),
            ),
            // badge-check
            "checkmark.seal" to listOf(
                p("M3.85,8.62 C3.553,7.284,3.961,5.889,4.929,4.922 C5.898,3.955,7.294,3.551,8.63,3.85 C9.365,2.7,10.635,2.005,12,2.005 C13.365,2.005,14.635,2.7,15.37,3.85 C16.708,3.549,18.106,3.955,19.076,4.924 C20.045,5.894,20.451,7.292,20.15,8.63 C21.3,9.365,21.995,10.635,21.995,12 C21.995,13.365,21.3,14.635,20.15,15.37 C20.449,16.706,20.045,18.102,19.078,19.071 C18.111,20.039,16.716,20.447,15.38,20.15 C14.646,21.304,13.373,22.003,12.005,22.003 C10.637,22.003,9.364,21.304,8.63,20.15 C7.294,20.449,5.898,20.045,4.929,19.078 C3.961,18.111,3.553,16.716,3.85,15.38 C2.691,14.647,1.989,13.371,1.989,12 C1.989,10.629,2.691,9.353,3.85,8.62"),
                p("M16,9 L10.5,14.5 L8,12"),
            ),
            // search
            "magnifyingglass" to listOf(
                p("M21,21 L16.66,16.66"),
                o(11f, 11f, 8f),
            ),
            // inbox
            "tray" to listOf(
                p("M22,12 L16,12 L14,15 L10,15 L8,12 L2,12"),
                p("M5.45,5.11 L2,12 L2,18 C2,19.105,2.895,20,4,20 L20,20 C21.105,20,22,19.105,22,18 L22,12 L18.55,5.11 C18.212,4.43,17.519,4,16.76,4 L7.24,4 C6.481,4,5.788,4.43,5.45,5.11"),
            ),
            // siren
            "sos" to listOf(
                p("M7,18 L7,12 C7,9.239,9.239,7,12,7 C14.761,7,17,9.239,17,12 L17,18"),
                p("M5,21 C5,21.552,5.448,22,6,22 L18,22 C18.552,22,19,21.552,19,21 L19,20 C19,18.895,18.105,18,17,18 L7,18 C5.895,18,5,18.895,5,20 Z"),
                p("M21,12 L22,12"),
                p("M18.5,4.5 L18,5"),
                p("M2,12 L3,12"),
                p("M12,2 L12,3"),
                p("M4.929,4.929 L5.636,5.636"),
                p("M12,12 L12,18"),
            ),
            // shapes
            "shapes" to listOf(
                p("M8.3,10 C8.037,10.014,7.788,9.88,7.656,9.652 C7.524,9.425,7.531,9.142,7.674,8.921 L11.4,3 C11.519,2.786,11.742,2.649,11.987,2.64 C12.232,2.631,12.464,2.752,12.598,2.957 L16.3,8.9 C16.449,9.114,16.467,9.392,16.347,9.623 C16.227,9.854,15.988,9.999,15.728,10 Z"),
                r(3f, 14f, 10f, 21f, 1f),
                o(17.5f, 17.5f, 3.5f),
            ),
            // download
            "download" to listOf(
                p("M12,15 L12,3"),
                p("M21,15 L21,19 C21,20.105,20.105,21,19,21 L5,21 C3.895,21,3,20.105,3,19 L3,15"),
                p("M7,10 L12,15 L17,10"),
            ),
            // file-text
            "doc.text" to listOf(
                p("M6,22 C4.895,22,4,21.105,4,20 L4,4 C4,2.895,4.895,2,6,2 L14,2 C14.639,1.999,15.253,2.253,15.704,2.706 L19.292,6.294 C19.746,6.745,20.001,7.36,20,8 L20,20 C20,21.105,19.105,22,18,22 Z"),
                p("M14,2 L14,7 C14,7.552,14.448,8,15,8 L20,8"),
                p("M10,9 L8,9"),
                p("M16,13 L8,13"),
                p("M16,17 L8,17"),
            ),
            // house
            "house" to listOf(
                p("M15,21 L15,13 C15,12.448,14.552,12,14,12 L10,12 C9.448,12,9,12.448,9,13 L9,21"),
                p("M3,10 C3,9.411,3.259,8.852,3.709,8.472 L10.709,2.472 C11.454,1.842,12.546,1.842,13.291,2.472 L20.291,8.472 C20.741,8.852,21,9.411,21,10 L21,19 C21,20.105,20.105,21,19,21 L5,21 C3.895,21,3,20.105,3,19 Z"),
            ),
        )
    }
}
