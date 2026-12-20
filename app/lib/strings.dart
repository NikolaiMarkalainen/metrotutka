/// Every user-visible string in the app. The app is Finnish only
/// (see "Language: Finnish only" in docs/CONCEPT.md): add new text here, in Finnish.
abstract final class S {
  static const appTitle = 'Metrotutka';
  static const connecting = 'Yhdistetään…';
  static String trainCount(int n) => n == 1 ? '1 juna' : '$n junaa';

  // Navigation
  static const tabLine = 'Linja';
  static const tabTrains = 'Junat';

  // Line view
  static const towardsVuosaari = 'M1 → Vuosaari';
  static const towardsMellunmaki = 'M2 → Mellunmäki';
  static const positionUnknownSection = 'Sijainti tuntematon';
  static const legendHint = 'Junat näkyvät asemalla tai asemien välissä · ↑ länteen ↓ itään';

  // Train list
  static const filterAll = 'Kaikki';
  static String atStation(String name) => 'asemalla $name';
  static String betweenStations(String from, String to) => '$from → $to';
  static String heading(String to) => '→ $to';

  // Time
  static String secondsShort(int s) => '$s s';
  static String minutesShort(int m) => '$m min';
  static String ago(String d) => '$d sitten';

  // Train detail
  static String shiftTitle(int shift) => 'Vuoro $shift';
  static String trainTitle(String id) => 'Juna $id';
  static const notInFeed = 'Juna ei ole enää reaaliaikaisessa tilannekuvassa.';
  static const shift = 'Vuoro';
  static const shiftNotMapped = 'ei tiedossa';
  static const lineField = 'HFP-linjanumero';
  static const lineNotReported = 'ei vielä ilmoitettu';
  static const direction = 'Suunta';
  static const location = 'Sijainti';
  static const nextStationLabel = 'Seuraava asema';
  static const unknown = 'tuntematon';
  static const speed = 'Nopeus';
  static String kmh(int v) => '$v km/h';
  static const tripStart = 'Lähtöaika';
  static const dayType = 'Päivätyyppi';
  static const lastSeen = 'Viimeksi nähty';
  static const tagShift = 'Merkitse vuoronumero';
  static const tagNeedsLine = 'Vuoronumeron voi merkitä, kun syöte on ilmoittanut junan linjanumeron.';

  // Tag shift dialog
  static String tagDialogTitle(String id) => 'Vuoro junalle $id';
  static String tagDialogBody(int line, String dayType) =>
      'Linjanumero $line yhdistetään tähän vuoronumeroon päivätyypillä $dayType.';
  static const shiftNumber = 'Vuoronumero';
  static const enterShiftNumber = 'Anna vuoronumero';
  static const saveFailed = 'Tallennus epäonnistui. Tarkista, että taustapalvelu on käynnissä.';
  static const cancel = 'Peruuta';
  static const save = 'Tallenna';
}
