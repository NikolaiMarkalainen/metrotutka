# Release notes for the next app release

What changed for people using the app since the previous release, in Finnish
and English. Rewrite both sections before shipping (pushing `release`):
`tools/release_notes.py` puts them above the install guide on the GitHub
release. If this file is not changed for a release, the notes list the commit
subjects instead.

## Suomeksi
- Juna näkyy asemalla vasta, kun se on pysähtynyt sinne, ja siirtyy asemien väliin heti lähdettyään. Aiemmin juna näkyi asemalla noin 10 sekuntia liian aikaisin ja liian pitkään.
- Linja-näkymä ei enää hypi junien liikkuessa: jokaisella asemalla ja asemaväleillä on nyt oma kiinteä paikkansa.

## In English
- A train now shows at a station only once it has stopped there, and moves between the stations as soon as it leaves. Before, it showed at the station about 10 seconds too early and too long.
- The Linja view no longer jumps as trains move: every station and every gap between stations now has its own fixed place.
