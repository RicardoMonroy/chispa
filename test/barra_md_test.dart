import 'package:chispa/ui/barra_md.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

TextEditingValue _v(String t, [int? c]) => TextEditingValue(
  text: t,
  selection: TextSelection.collapsed(offset: c ?? t.length),
);

void main() {
  test('envolver: selección o relleno seleccionado', () {
    final sel = envolver(
      const TextEditingValue(
        text: 'hola mundo',
        selection: TextSelection(baseOffset: 5, extentOffset: 10),
      ),
      '**',
      '**',
    );
    expect(sel.text, 'hola **mundo**');
    final vacio = envolver(_v('a '), '_', '_', relleno: 'texto');
    expect(vacio.text, 'a _texto_');
    expect(vacio.selection.textInside(vacio.text), 'texto');
  });

  test('alternarLinea: pone, cambia y quita la marca', () {
    expect(alternarLinea(_v('uno\ndos', 1), '- ').text, '- uno\ndos');
    expect(alternarLinea(_v('- uno', 2), '- [ ] ').text, '- [ ] uno');
    expect(alternarLinea(_v('> uno', 2), '> ').text, 'uno');
  });

  test('continuarLista: repite la marca y termina con elemento vacío', () {
    expect(continuarLista(_v('- [x] pan\n'), 9)!.text, '- [x] pan\n- [ ] ');
    expect(continuarLista(_v('  3. b\n'), 6)!.text, '  3. b\n  4. ');
    expect(continuarLista(_v('a\n- \n'), 4)!.text, 'a\n');
    expect(continuarLista(_v('texto\n'), 5), isNull);
    expect(continuarLista(_v('- a\nb'), 4), isNull);
  });
}
