#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Shows `touchBar` across the whole Touch Bar, even when another app is frontmost.
void TBPresentSystemModal(NSTouchBar *touchBar, NSTouchBarItemIdentifier trayIdentifier);
/// Hides the system modal bar (the control strip button can bring it back).
void TBMinimizeSystemModal(NSTouchBar *touchBar);
/// Puts `item` into the control strip (right side of the Touch Bar).
void TBAddSystemTrayItem(NSTouchBarItem *item);
void TBSetControlStripPresence(NSTouchBarItemIdentifier identifier, BOOL present);
void TBShowsCloseBoxWhenFrontMost(BOOL shows);

NS_ASSUME_NONNULL_END
