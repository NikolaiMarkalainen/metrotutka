# Release notes for the next app release

What changed for people using the app since the previous release, in Finnish
and English. Rewrite both sections before shipping (pushing `release`):
`tools/release_notes.py` puts them above the install guide on the GitHub
release. If this file is not changed for a release, the notes list the commit
subjects instead.

## Suomeksi
- Junat näkyvät nyt oikealla haaralla myös silloin, kun linja ajaa poikkeavaa reittiä. Esimerkiksi myöhäisillan M1-junat Mellunmäestä näkyivät aiemmin Puotilassa, kunnes ne saapuivat Itäkeskukseen.
- Myös näiden junien saapumisajat asemille ovat nyt oikein.

## In English
- Trains now show on the right branch even when a line runs a different route than usual. For example, late-evening M1 trains from Mellunmäki used to show at Puotila until they reached Itäkeskus.
- The arrival times of these trains are now right too.
