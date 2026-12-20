import 'package:material_ui/material_ui.dart';

import 'models.dart';
import 'strings.dart';

/// Cars per unit: M300 units have four cars, M100 and M200 units two.
int carsPerUnit(String model) => model == 'M300' ? 4 : 2;

/// Car letters from the west end (Kivenlahti/Tapiola) to the east end, one entry per car.
///
/// Only the M300 uses car letters: A–D, with A at the west end, so A leads westbound
/// and D leads eastbound. M100 and M200 cars follow different numbering that the feed
/// does not reveal (it only sends the unit number), so their entries are null.
List<String?> carLettersWestToEast(Train t) {
  final n = carsPerUnit(t.model) * t.units.length;
  if (t.model != 'M300') return List.filled(n, null);
  return [for (var i = 0; i < n; i++) String.fromCharCode(65 + i % 4)];
}

/// The letter of the car at the front in the direction of travel; null when not known (M100, M200).
String? frontCar(Train t) {
  final cars = carLettersWestToEast(t);
  return t.westbound ? cars.first : cars.last;
}

/// A black-on-white line drawing of the train, west end on the left:
/// cars with their letters, the front car marked, the travel direction and the units.
class TrainDiagram extends StatelessWidget {
  const TrainDiagram({super.key, required this.train});
  final Train train;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: Colors.black, width: 1.5),
        borderRadius: BorderRadius.circular(4),
      ),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            S.trainLayoutTitle,
            style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w600, letterSpacing: 1.2, fontSize: 12),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 176,
            width: double.infinity,
            child: CustomPaint(painter: _TrainPainter(train)),
          ),
          if (train.units.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(S.unitOrderUnknown, style: const TextStyle(color: Colors.black54, fontSize: 11)),
            ),
        ],
      ),
    );
  }
}

class _TrainPainter extends CustomPainter {
  _TrainPainter(this.train);
  final Train train;

  static const ink = Colors.black;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    final thin = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    final fill = Paint()..color = ink;

    final cars = carLettersWestToEast(train);
    final perUnit = carsPerUnit(train.model);
    final west = train.westbound;
    const gap = 6.0; // coupler between cars
    const nose = 10.0; // sloped cab end
    final carW = (size.width - gap * (cars.length - 1)) / cars.length;
    const top = 54.0, carH = 38.0;
    final bottom = top + carH;

    // Direction of travel: an arrow towards the destination, above the train.
    const arrowY = 20.0;
    final ax0 = west ? size.width - 8 : 8.0, ax1 = west ? 8.0 : size.width - 8;
    canvas.drawLine(Offset(ax0, arrowY), Offset(ax1, arrowY), line);
    final dir = west ? 1.0 : -1.0;
    canvas.drawPath(
      Path()
        ..moveTo(ax1, arrowY)
        ..lineTo(ax1 + dir * 10, arrowY - 5)
        ..lineTo(ax1 + dir * 10, arrowY + 5)
        ..close(),
      fill,
    );
    _text(canvas, S.travelTowards(train.headsign), Offset(size.width / 2, arrowY - 16), bold: true, center: true);

    // Rail.
    canvas.drawLine(Offset(0, bottom + 12), Offset(size.width, bottom + 12), line);

    for (var i = 0; i < cars.length; i++) {
      final x0 = i * (carW + gap), x1 = x0 + carW;
      final isWestEnd = i == 0, isEastEnd = i == cars.length - 1;
      // Each unit has a cab at both ends; draw cab ends sloped.
      final cabLeft = i % perUnit == 0, cabRight = i % perUnit == perUnit - 1;
      final body = Path()
        ..moveTo(x0 + (cabLeft ? nose : 0), top)
        ..lineTo(x1 - (cabRight ? nose : 0), top)
        ..lineTo(x1, top + (cabRight ? nose : 0))
        ..lineTo(x1, bottom)
        ..lineTo(x0, bottom)
        ..lineTo(x0, top + (cabLeft ? nose : 0))
        ..close();
      canvas.drawPath(body, line);

      // Windows along the upper part, doors at three positions.
      final innerL = x0 + (cabLeft ? nose + 2 : 4), innerR = x1 - (cabRight ? nose + 2 : 4);
      for (final f in [0.17, 0.5, 0.83]) {
        final dx = x0 + carW * f;
        canvas.drawRect(Rect.fromLTRB(dx - 5, top + 9, dx + 5, bottom), thin);
      }
      for (final f in [0.33, 0.67]) {
        final wx = x0 + carW * f;
        canvas.drawRect(Rect.fromLTRB(wx - 6, top + 9, wx + 6, top + 19), thin);
      }
      if (cabLeft) canvas.drawRect(Rect.fromLTRB(innerL - 2, top + 9, innerL + 5, top + 19), thin);
      if (cabRight) canvas.drawRect(Rect.fromLTRB(innerR - 5, top + 9, innerR + 2, top + 19), thin);

      // Bogies.
      for (final f in [0.2, 0.8]) {
        canvas.drawCircle(Offset(x0 + carW * f - 4, bottom + 6), 3.5, line);
        canvas.drawCircle(Offset(x0 + carW * f + 4, bottom + 6), 3.5, line);
      }
      // Coupler to the next car.
      if (!isEastEnd) canvas.drawLine(Offset(x1, top + carH * 0.7), Offset(x1 + gap, top + carH * 0.7), line);

      // Car letter under the car; the front car is drawn heavier and marked.
      final isFront = west ? isWestEnd : isEastEnd;
      if (cars[i] case final letter?) {
        _text(canvas, letter, Offset((x0 + x1) / 2, bottom + 20), bold: isFront, center: true, size: isFront ? 16 : 13);
      }
      if (isFront) {
        canvas.drawPath(
          body,
          Paint()
            ..color = ink
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3,
        );
        _text(canvas, S.firstCar, Offset((x0 + x1) / 2, top - 15), center: true, size: 10);
      }
    }

    // Units: a bracket under the cars of each unit, labelled with its number.
    final unitY = bottom + 44;
    for (var u = 0; u < train.units.length; u++) {
      final x0 = u * perUnit * (carW + gap) + 2;
      final x1 = x0 + perUnit * carW + (perUnit - 1) * gap - 4;
      canvas.drawLine(Offset(x0, unitY - 5), Offset(x0, unitY), thin);
      canvas.drawLine(Offset(x0, unitY), Offset(x1, unitY), thin);
      canvas.drawLine(Offset(x1, unitY - 5), Offset(x1, unitY), thin);
      _text(canvas, S.unitNumber(train.units[u]), Offset((x0 + x1) / 2, unitY + 4), center: true, size: 11);
    }
  }

  void _text(Canvas canvas, String s, Offset at, {bool bold = false, bool center = false, double size = 12}) {
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(color: ink, fontSize: size, fontWeight: bold ? FontWeight.w700 : FontWeight.w400),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center ? at - Offset(tp.width / 2, 0) : at);
  }

  @override
  bool shouldRepaint(_TrainPainter old) =>
      old.train.id != train.id || old.train.westbound != train.westbound || old.train.headsign != train.headsign;
}
