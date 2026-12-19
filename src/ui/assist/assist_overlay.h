#pragma once

// Full-screen Assist screen on speaker panels. It appears when the wake word
// is heard (or an Assist start arrives) and follows speaker::assistUiPhase():
// Listening reacts to the live microphone level, Thinking runs while Home
// Assistant works on the answer, and Answering follows the speaker level
// while the answer plays. The look is the stored speaker::assistScreenStyle(),
// drawn from its screen file (assist_screen.h; the nine built-in screens'
// files are compiled in, assist_screen_files.h).
// When the conversation ends the screen hides and the panel shows what it
// showed before; a display that the wake word woke goes back to sleep. A tap
// hides the screen for the rest of the conversation.
//
// One 33 ms timer runs the screen file: no canvas, no layers and no
// allocation per frame. Only the areas the screen marks dirty redraw. The screen underneath is hidden while the overlay shows: LVGL
// looks for a covering object only among the screen's children, so an
// opaque overlay on the top layer would still have the whole tile grid
// drawn under every changed pixel (on the 7B that was most of each frame).
//
// Threading: every function runs on the Arduino loop task.

namespace assist_overlay {

// Active loop, beside speaker::service(): shows, updates and hides the
// screen. Does nothing on panels without a speaker.
void service();

// Sleep loop: wakes the display when a conversation starts. Returns true
// when it did; the caller then leaves the sleep branch.
bool serviceSleep();

// Settings: plays listening, thinking and answering once with the stored
// style and a simulated voice, then hides. Ignored during a conversation
// and while the card is chosen.
void preview();

// The chosen Assist look is upstream's Assist card (assist_card.h,
// AssistScreenStyle::Card, no screen file from Home Assistant chosen): the
// card shows and this screen stays hidden. Any other choice hides the card.
bool cardChosen();

// The screen shows (a conversation or a preview). Other cards that would
// open over it, such as a new message, wait while it does.
bool showing();

}  // namespace assist_overlay
