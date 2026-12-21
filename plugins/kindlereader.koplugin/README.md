# Kindle-style reader menus (kindlereader.koplugin)

Replaces KOReader's own menus on the reading screen with the two reader
screens from the greyscale mockup (Kindle Paperwhite 1, 758 × 1024), in the
same bold style as the Kindle home screen plugin.

| Gesture | Opens |
| --- | --- |
| Swipe down from the top of the page, or tap the top of the page | Toolbar |
| Swipe up from the bottom of the page, or tap the bottom of the page | Page navigator |

KOReader's top menu and bottom settings panel no longer open from those
gestures. They are still one tap away:

* Toolbar › Menu › **KOReader menu** opens KOReader's full menu.
* Toolbar › Aa › **All reading settings** opens KOReader's bottom settings panel.

## Toolbar

| Button | Does |
| --- | --- |
| Home | Closes the book and goes to the home screen. |
| Back | Goes back to where you jumped from (link, Go To, navigator). If there is nowhere to go back to, leaves the book like the Kindle's Back. |
| Light | Frontlight dialog. |
| Store | OPDS catalog (free online book catalogs). |
| Search | Search in the book. |
| Menu | Book information, Reading statistics, Highlights and notes, Sync reading position (KOSync), KOReader menu. |
| Aa | EPUB and other reflowable books: text size A / A, line spacing, font, All reading settings. PDF/DjVu: Fit page, Fit width, All reading settings. |
| Go To | Contents, Bookmarks, Beginning, Page or location…, Page navigator. |
| Night | Night mode on/off (the moon is filled when on). |
| Share | A QR code with the title, author, page and chapter, to scan with a phone (the Kindle has nothing else to share to). |
| Bookmark | Bookmarks this page (the ribbon is filled when the page is bookmarked). |

Under the buttons: the book's title and author, and the current chapter.
Tap the page below the toolbar, or swipe up, to close it.

## Page navigator

* **Card**: a thumbnail of the page, "Page 35 of 845", the chapter, and
  `<` `>` to turn one page. The **X** on the card's corner closes the card and
  the bar together.
* **Slider**: drag the knob (or tap the bar) to jump to any page. While you
  drag, the card shows the page under your finger; the book jumps when you
  lift your finger. Ticks under the bar are chapter starts.
* **Prev chapter / Back to page N / Next chapter**. "Back to page N" returns
  to where you were when you opened the navigator.

Tap the page outside the card and bar, or swipe down, to close it.

## Turning it off

KOReader menu › Settings tab (screen icon) › **Kindle-style reader menus**.
Unticked, the top and bottom gestures open KOReader's menus again.

Both screens can also be bound to any gesture in Taps and gestures
("Kindle reader toolbar", "Kindle page navigator").
