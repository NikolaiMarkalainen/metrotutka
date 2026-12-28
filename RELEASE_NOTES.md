# Release notes for the next app release

What changed for people using the app since the previous release, in Finnish
and English. Rewrite both sections before shipping (pushing `release`):
`tools/release_notes.py` puts them above the install guide on the GitHub
release. If this file is not changed for a release, the notes list the commit
subjects instead.

## Suomeksi
- Linja-näkymän "?"-lähtö poistuu päätösasemalta heti, kun juna on lähtenyt, ja seuraava lähtö tulee tilalle. Aiemmin se saattoi jäädä näkyviin junan jo lähdettyä.
- "?"-lähdöt näkyvät vain linjojen päissä: Kivenlahdessa, Vuosaaressa ja Mellunmäessä.

## In English
- In the Linja view, the "?" departure now goes away as soon as the train has left the end of the line, and the next departure takes its place. Before, it could stay on screen after the train had gone.
- "?" departures are shown only at the ends of the lines: Kivenlahti, Vuosaari and Mellunmäki.
