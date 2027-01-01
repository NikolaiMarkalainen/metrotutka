# Release notes for the next app release

What changed for people using the app since the previous release, in Finnish
and English. Rewrite both sections before shipping (pushing `release`):
`tools/release_notes.py` puts them above the install guide on the GitHub
release. If this file is not changed for a release, the notes list the commit
subjects instead.

## Suomeksi
- Aseman saapuvien junien listan voi nyt rajata linjaan: valitse Kaikki, M1 tai M2. Rajaus koskee myös aikataulun mukaisia junia.
- Listan otsikoista Itään ja Länteen voi valita määränpään samalla tavalla kuin linjanäkymässä.
- Kaksi eri junaa ei enää näy yhtenä junana, joka hyppii paikasta toiseen. Korjaus on palvelimella, joten se toimii myös sovelluksen vanhemmissa versioissa.

## In English
- The list of trains arriving at a station can now be limited to one line: choose Kaikki (all), M1 or M2. This covers scheduled trains too.
- The list's Itään (east) and Länteen (west) headers now let you choose a destination, as in the line view.
- Two different trains no longer show as one train that jumps from place to place. The fix is on the server, so it also works in older versions of the app.
