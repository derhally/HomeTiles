#pragma once

// HOMETILES_ASSIST_DATA_SCREENS: Assist screens drawn from screen files
// (assist_screen.h). On by default on every panel with Assist (a speaker
// board): the nine built-in screen styles are drawn from their files,
// compiled into the firmware (assist_screen_files.h). The tenth choice,
// Card, is upstream's Assist card and has no file. When no file loads, only
// the phase text shows. A build without a speaker has no Assist screen at all.
// A build may set it explicitly (the desktop lab and the host tests do).

#ifndef HOMETILES_ASSIST_DATA_SCREENS
#include "src/audio/speaker_select.h"
#if defined(HOMETILES_SPEAKER)
#define HOMETILES_ASSIST_DATA_SCREENS 1
#else
#define HOMETILES_ASSIST_DATA_SCREENS 0
#endif
#endif
