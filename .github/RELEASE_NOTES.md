# FT Ham 1.3.5

Thank you to everyone who reported problems with log sync since 1.3.4, and to the operator who helped track down the LoTW certificate import.

This version is about getting your QSOs where they belong. eQSL uploads work again, LoTW certificates import, and QRZ and LoTW now tell you when something is wrong instead of failing quietly.

## Logbook and sync (Premium)

* eQSL uploads work again. Each QSO is sent the way eQSL expects, and a slow answer from eQSL no longer counts as a failure
* LoTW certificates (.p12) saved with TQSL import from On My iPhone and from iCloud Drive. A certificate saved without a password imports too
* A failed LoTW import says what went wrong: wrong password, a file iOS cannot read, or a certificate with no private key
* A QSO that QRZ already has is marked as uploaded instead of staying pending forever
* If QRZ refuses your API key, or LoTW refuses your callsign or password, the settings screen says so
* A space or line break at the end of a pasted QRZ key or LoTW password is ignored
* FT4 QSOs are written as MODE MFSK with SUBMODE FT4 in ADIF exports and uploads, as the ADIF standard asks

## iPhone landscape

* The status bar and the cycle progress share one row
* TX/RX shows every button, and controls and lists no longer run off the screen
* The waterfall shows the whole spectrum, with its buttons in a row on top
* No more empty gap above the Logbook and Settings titles on iOS 26

## Fixed

* Features that are meant to be on are on from the first launch, even before the app's settings have downloaded

**Full Changelog**: https://github.com/pablots25/ft_ham/compare/1.3.4...1.3.5
