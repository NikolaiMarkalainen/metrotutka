# Release notes for the next app release

What changed for people using the app since the previous release, in Finnish
and English. Rewrite both sections before shipping (pushing `release`):
`tools/release_notes.py` puts them above the install guide on the GitHub
release. If this file is not changed for a release, the notes list the commit
subjects instead.

## Suomeksi
- Junat eivät enää hypi edestakaisin nykyisen paikkansa ja aiemman aseman välillä. Korjaus on palvelimella, joten se toimii myös sovelluksen vanhemmissa versioissa.
- Vuoronumero pysyy liikkuvalla junalla, vaikka junan toisen yksikön sijainti olisi jumissa.

## In English
- Trains no longer jump back and forth between where they are and an earlier station. The fix is on the server, so it also works in older versions of the app.
- The shift number stays with the moving train even if the position of its other unit is stuck.
