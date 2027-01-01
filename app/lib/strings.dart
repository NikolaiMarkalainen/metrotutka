/// Every user-visible string in the app. The app is Finnish only
/// (see "Language: Finnish only" in docs/CONCEPT.md): add new text here, in Finnish.
abstract final class S {
  static const appTitle = 'Metrotutka';
  static const connecting = 'Yhdistetään…';
  static String trainCount(int n) => n == 1 ? '1 juna' : '$n junaa';

  // Navigation
  static const tabLine = 'Linja';
  static const tabTrains = 'Junat';
  static const tabSettings = 'Asetukset';

  // Line view
  static const towardsVuosaari = 'M1 → Vuosaari';
  static const towardsMellunmaki = 'M2 → Mellunmäki';
  static const positionUnknownSection = 'Sijainti tuntematon';
  static const legendHint = 'Junat näkyvät asemalla tai asemien välissä. Punainen +3 = myöhässä 3 min.';
  static const westbound = 'Länteen';
  static const eastbound = 'Itään';
  static const westboundEnds = 'Kivenlahti · Tapiola';
  static const eastboundEnds = 'Vuosaari · Mellunmäki';
  static const chooseDestination = 'Valitse määränpää';
  static String onlyTo(String destination) => 'Vain $destination';

  // Train list
  static const filterAll = 'Kaikki';
  static const lines = ['M1', 'M2'];
  static const searchShift = 'Hae vuoronumerolla';
  static const clearSearch = 'Tyhjennä haku';
  static String shiftNotFound(String q) => 'Vuoronumeroa $q ei löytynyt.';
  static const shiftNotFoundHint = 'Juna näkyy haussa, kun se on ilmoittanut vuoronumeronsa.';
  static String atStation(String name) => 'asemalla $name';
  static String betweenStations(String from, String to) => '$from → $to';
  static String heading(String to) => '→ $to';

  // Time to next station
  static const etaLabel = 'Aikaa seuraavalle asemalle';

  // Delays (compared with the HSL timetable)
  static const schedule = 'Aikataulu';
  static const onSchedule = 'Aikataulussa';
  static String late(int minutes) => 'Myöhässä $minutes min';
  static String lateShort(int minutes) => '+$minutes';

  // Disruption notices (HSL)
  static const alertsTitle = 'Häiriötiedotteet';
  static String moreAlerts(int n) => '+$n muuta';
  static const readMore = 'Lue lisää hsl.fi:stä';
  static const close = 'Sulje';
  static const arriving = 'saapuu';

  /// Rounded so the figure doesn't pretend to more precision than the estimate has.
  static String eta(int seconds) {
    if (seconds < 5) return arriving;
    final r5 = (seconds / 5).round() * 5;
    if (r5 < 60) return '$r5 s';
    final r = (seconds / 10).round() * 10;
    final m = r ~/ 60, s = r % 60;
    return s == 0 ? '$m min' : '$m min $s s';
  }

  // Own location (nearest station)
  static const showLocation = 'Näytä lähin asemani';
  static const hideLocation = 'Piilota sijaintini';
  static String nextTrainsAt(String station) => 'Seuraavat junat · $station';
  static const atStationNow = 'asemalla';
  static const noTrainComing = 'Ei tulossa';
  static const hideNextTrains = 'Piilota seuraavat junat';
  static const showNextTrains = 'Näytä seuraavat junat';
  static const allArrivals = 'Kaikki saapuvat';
  static String arrivalsAt(String station) => 'Saapuvat junat · $station';
  static const arrivalsHint =
      'Liikkeellä olevien junien aika on arvio niiden sijainnista. Aikataulu = juna ei vielä liikenteessä, aika HSL:n aikataulusta.';
  static const scheduled = 'Aikataulu';
  static const departsNow = 'lähtee nyt';
  static String departsIn(int seconds) => seconds < 5 ? departsNow : 'lähtö ${eta(seconds)}';
  static const unknownDeparture = 'Seuraava lähtö aikataulun mukaan. Juna ja sen malli selviävät, kun se lähtee.';

  /// App version (build) and backend commit, numbers only.
  static String versionInfo(String app, String? backend) => '$app · ${backend ?? '?'}';
  static const devBuild = 'kehitysversio';
  static String updateAvailable(String version) => 'Uusi versio $version saatavilla';
  static const checkUpdates = 'Tarkista päivitykset';
  static const checkUpdatesHint = 'Avaa uusimman version GitHubissa';
  static const download = 'Lataa';

  // Model colour picker.
  static String changeColor(String model) => 'Vaihda mallin $model väri';
  static String modelColorTitle(String model) => 'Mallin $model väri';
  static const resetColor = 'Palauta oletusväri';
  static const customColor = 'Oma väri';
  static const customColorHint = 'Valitse sävy palkista ja vaaleus ruudusta.';
  static const hueLabel = 'Sävy';
  static const shadeLabel = 'Värikylläisyys ja kirkkaus';
  static const colorNames = [
    'Siniharmaa',
    'Turkoosi',
    'Violetti',
    'Sininen',
    'Indigo',
    'Syaani',
    'Vihreä',
    'Limenvihreä',
    'Keltainen',
    'Punainen',
    'Pinkki',
    'Ruskea',
    'Vaaleanharmaa',
    'Musta',
    'Liuskeenharmaa',
  ];
  static String showMore(int left) => 'Näytä lisää ($left)';
  static const endOfDay = 'Ei enempää junia tänään.';
  static String stationArrivals(String station) => 'Näytä saapuvat junat: $station';
  static const noArrivals = 'Asemalle ei ole juuri nyt tulossa junia.';
  static String clock(DateTime t) => 'klo ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  static const locationDenied = 'Sijaintilupaa ei annettu. Voit sallia sen puhelimen asetuksista.';
  static const locationServiceOff = 'Sijaintipalvelu on pois päältä.';
  static const locationFailed = 'Sijaintia ei saatu.';

  // Theme
  static const themeSystem = 'Teema: järjestelmän mukaan';
  static const themeLight = 'Teema: vaalea';
  static const themeDark = 'Teema: tumma';
  static const themeAuto = 'Puhelimen mukaan';
  static const themeLightShort = 'Vaalea';
  static const themeDarkShort = 'Tumma';

  // Settings tab
  static const settingsLook = 'Teema';
  static const settingsColors = 'Junamallien värit';
  static const settingsAbout = 'Tietoja';
  static const settingsStations = 'Asemat';
  static const settingsLineView = 'Linja-näkymä';
  static const showLineHeader = 'Näytä suunnat ja mallien selite';
  static const showLineHeaderHint =
      'Itään- ja Länteen-otsikot sekä mallien selite näkymän yläosassa. Piilota, kun näkymä on jo tuttu.';
  static const shortStationNames = 'Lyhyet asemien nimet';
  static const shortStationNamesHint = 'Esimerkiksi Rautatientori → RT ja Itäkeskus → IK.';

  /// Station abbreviations for the "Lyhyet asemien nimet" setting, from the
  /// "Lyhenne" column of https://fi.wikipedia.org/wiki/Luettelo_Helsingin_metroasemista
  /// (read 2026-12-21). Aalto-yliopisto is OTA after its old name, Otaniemi.
  /// Every station must be here.
  static const stationShort = {
    'Kivenlahti': 'KIL',
    'Espoonlahti': 'ESL',
    'Soukka': 'SOU',
    'Kaitaa': 'KAI',
    'Finnoo': 'FIN',
    'Matinkylä': 'MAK',
    'Niittykumpu': 'NIK',
    'Urheilupuisto': 'URP',
    'Tapiola': 'TAP',
    'Aalto-yliopisto': 'OTA',
    'Keilaniemi': 'KEN',
    'Koivusaari': 'KOS',
    'Lauttasaari': 'LAS',
    'Ruoholahti': 'RL',
    'Kamppi': 'KP',
    'Rautatientori': 'RT',
    'Helsingin yliopisto': 'HY',
    'Hakaniemi': 'HT',
    'Sörnäinen': 'SN',
    'Kalasatama': 'KA',
    'Kulosaari': 'KS',
    'Herttoniemi': 'HN',
    'Siilitie': 'ST',
    'Itäkeskus': 'IK',
    'Puotila': 'PT',
    'Rastila': 'RS',
    'Vuosaari': 'VS',
    'Myllypuro': 'MP',
    'Kontula': 'KL',
    'Mellunmäki': 'MM',
  };
  static const resetColors = 'Palauta kaikki oletusvärit';
  static const uniformColor = 'Sama väri kaikille junille';
  static const allTrains = 'Kaikki junat';
  static const allTrainsColorTitle = 'Kaikkien junien väri';
  static const changeAllTrainsColor = 'Vaihda kaikkien junien väri';
  static const uniformColorHint = 'Malli näkyy pillerin pisteistä: yksi M100, kaksi M200, kolme M300.';
  static const locationPrivacy = 'Sijaintisi pysyy puhelimessa, eikä sitä lähetetä minnekään.';
  static const nextTrainsHint = 'Lähimmän asemasi seuraavat junat näytön yläosassa.';
  static const dataSource = 'Tiedot: HSL';
  static const dataSourceDetail = 'Reaaliaikainen sijaintidata ja aikataulut, HSL:n avoin data (CC BY 4.0).';

  // Time
  static String secondsShort(int s) => '$s s';
  static String minutesShort(int m) => '$m min';
  static String ago(String d) => '$d sitten';

  // Train detail
  static String shiftTitle(int shift) => 'Vuoronumero $shift';
  static String trainTitle(String id) => 'Juna $id';
  static const notInFeed = 'Juna ei ole enää reaaliaikaisessa tilannekuvassa.';
  static const shiftNumber = 'Vuoronumero';
  static const shiftNotReported = 'ei vielä ilmoitettu';
  static const direction = 'Suunta';
  static const location = 'Sijainti';
  static const nextStationLabel = 'Seuraava asema';
  static const unknown = 'tuntematon';
  static const speed = 'Nopeus';
  static String kmh(int v) => '$v km/h';
  static const tripStart = 'Lähtöaika';
  static const lastSeen = 'Viimeksi nähty';
}
