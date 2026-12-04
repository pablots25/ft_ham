# FT Ham 1.3.3

Thank you to everyone who sent feedback, bug reports and support since 1.3.2.

FT Ham now feels at home on a Mac. On Apple silicon Macs the app gets a desktop layout, a full logbook table, keyboard shortcuts and working audio from your radio's interface. iPhone and iPad get a shorter first run, a richer logbook and steadier CAT.

## Mac

* A sidebar replaces the tab bar, and it can be hidden from the View menu or the header
* The dashboard is the default view. Without Premium the Mac shows the wide vertical view
* Settings open in two columns, and the View menu zooms the whole window larger or smaller (⌘+, ⌘− and ⌘0)
* The window title shows the band, mode and dial frequency, so they appear in the Dock and Mission Control
* Radio commands live in the menu bar with shortcuts: ⌘T for Auto TX, ⌘R for RX, Esc or ⌘. to stop TX
* Option-Up and Option-Down pick a decoded message, and ⌘Return answers it
* Right-click a decoded message for its actions, or the waterfall to set the TX frequency
* RX and TX stay on time while the window is hidden, minimized or in the background
* Choose your radio's audio interface as the input in Audio settings. The app warns when it is listening to the built-in microphone or playing TX audio through the speakers
* The microphone works after the first permission prompt, and the app explains how to turn access back on when it is off
* CAT settings include a guide to setting up rigctld on a Mac
* Scrolling zooms the map, with a mouse wheel, a Magic Mouse or two fingers on the trackpad. Zoom buttons do the same
* Content scrolls under the header bar instead of being cut at its edge

## Logbook

* On a Mac the logbook is a table with sortable columns, multiple selection, a resizable detail panel and a summary line. Date and time have their own columns, and the table scrolls sideways when the window is narrow, so no column is cut. Drag QSOs out of the table to export them as ADIF
* On iPhone and iPad a QSO opens under its row, with first DXCC and first grid badges, the grid on a map and a link to QRZ.com
* Edit moves to a small pencil in the corner of the open QSO, and stays in the context menu
* A card at the top of the logbook sums up your QSOs and opens Statistics

## Setup and audio

* The first run is four steps: Welcome, Your Station, What You Need and Ready to go. The feature tour moved to Tutorials in Settings
* Notification access is asked the first time RX starts, when the "RX paused in the background" alert matters
* Microphone access is asked when RX starts if it was never granted
* Turning on the automatic locator asks for location access, and the map explains what to do when access is off
* iPhone and iPad can choose a USB sound card or the radio's USB audio as the input in Audio settings

## CAT

* CAT no longer hangs when rigctld does not answer. A connection attempt gives up after 4 seconds
* After a dropped connection CAT retries at least every 10 seconds, so it comes back soon after rigctld restarts
* The app stops polling the rig while CAT is disconnected
* The CAT status shows next to the controls, and the port shows without a thousands separator

## PSK Reporter

* Spots follow the PSK Reporter spec: batches every 5 minutes from one stable connection, with repeat spots of the same station left out
* Only live decodes of real callsigns are reported, never free text, your own call or decodes from a recording
* The reported frequency is the real RF frequency, dial plus audio offset, also on a custom band
* The Reporting screen in Settings is now called PSK Reporter. It explains what is shared the first time you turn it on, lets you choose FT8 and FT4 separately, adds an optional antenna and warns when your callsign or grid is missing
* A crash when a decode had no valid SNR or frequency is fixed

## Fixed

* CQ modifiers that FT8 and FT4 cannot encode, such as 5B or DX1, are no longer sent. The field says why, and CQ goes out without a modifier until it is fixed
* The iPad dashboard requires Premium, as intended
* NEW GRID and NEW DXCC each have their own help tip in Settings
* The waterfall help is complete in English, and CAT and statistics labels are translated
* QRZ, LoTW and eQSL confirmations are only checked for services you have set up
* Premium features wait for your purchases to load at launch instead of showing as locked for a moment
* If Premium ends while the app is closed, CAT, PSK Reporter and logbook uploads stop. Their settings are kept

**Full Changelog**: https://github.com/pablots25/ft_ham/compare/1.3.2...1.3.3
