# Kindle home screen (kindlehome.koplugin)

A Kindle-style home screen for KOReader, built from the greyscale mockup made
for the Kindle Paperwhite 1 (758 × 1024). It opens on top of the file browser
every time the file browser opens (at start-up and when you close a book).

## What is on the screen

| Mockup | In KOReader |
| --- | --- |
| Status bar: name, clock, Wi-Fi, battery | Name is set with Menu › Rename this Kindle. Clock follows the 12/24-hour setting. Wi-Fi icon shows when Wi-Fi is on (grey when not connected). Battery shows a white `+` while charging. |
| Home | Back to All Items, page 1, and re-scans the home folder. |
| Back | Opens the last book you read (like Kindle's Back from Home). |
| Light | KOReader's frontlight dialog. |
| Store | There is no Kindle Store in KOReader, so this opens the OPDS catalog (free online catalogs such as Project Gutenberg / Standard Ebooks). |
| Search | KOReader's file search. |
| Menu | File browser, KOReader menu, Reading history, Refresh library, Rename this Kindle. |
| All Items / Books / Docs / Periodicals / Collections | Books = epub, mobi, azw, azw3, fb2, prc. Docs = pdf, djvu, txt, html, doc(x), rtf and the rest. Periodicals = cbz/cbr comics plus anything in a folder named news, magazine(s), newspaper(s) or periodical(s) (the News downloader saves to `news`). Collections = KOReader collections; tap one to see its books. |
| Sort by Recent / Title / Author / Collection | Recent = last opened, or date added if never opened. Title and Author come from the book's metadata (Cover browser database), falling back to the file name. |
| Cover / list toggle | Remembered between sessions. |
| Page 1 (cover view) | Like the stock Kindle: Continue reading card, one row of stock-size covers (215 × 325), "Discover new titles online › Tap Here" (opens the OPDS catalog) and a greyscale lakeside artwork (`art.svg`, original) along the bottom. Pages 2+ have only covers: 2 rows of 3. |
| Continue reading | The most recent unfinished book in your history, with page X of Y and a Resume button. Covers then shrink to fit 2 rows under it (162 × 245, 4 across on the Paperwhite); without the card (Docs, Collections) they grow to the stock 215 × 325, 3 across. Kindle's chapter name is not stored by KOReader without opening the book, so the card shows "Last read today / yesterday / date" instead. |
| Covers | Real covers from the Cover browser plugin's cache. Books without a cached cover get the mockup's plain cover; their real cover is extracted in the background and appears a moment later. |
| Page number | "1/2" right-aligned under the last row, as on the stock Kindle. Swipe left/right to change page; tapping the number goes to the next page. |
| Long-press a book, or ⋮ in the list | Open, mark as reading / on hold / finished, book information, show in file browser. |

Fonts: the mockup uses Literata and Inter, which KOReader does not ship. The
screen uses the bundled Noto Serif and Noto Sans, which are the closest match.

## Settings

File browser menu › (first tab) › Kindle home screen:

* Show home screen now
* Open home screen with the file browser (on by default)

You can also bind "Kindle home screen" to a gesture in Taps and gestures.

## Turning it off

* Untick "Open home screen with the file browser", or
* Tools › More tools › Plugin management › untick Kindle home screen, or
* delete the `plugins/kindlehome.koplugin` folder.
