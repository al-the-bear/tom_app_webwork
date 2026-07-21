import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pluto_grid/pluto_grid.dart';

void main() {
  testWidgets('pluto_grid compiles and pumps on this Flutter', (tester) async {
    final columns = [
      PlutoColumn(title: 'A', field: 'A', type: PlutoColumnType.text()),
    ];
    final rows = [
      PlutoRow(cells: {'A': PlutoCell(value: 'hello')}),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlutoGrid(columns: columns, rows: rows),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('hello'), findsOneWidget);
  });
}
