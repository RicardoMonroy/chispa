import 'package:material_ui/material_ui.dart';

import '../store/vault.dart';
import '../theme.dart';
import '../voz/dictado.dart';
import '../voz/whisper.dart';

/// Configuración: la carpeta de notas, la transcripción y los créditos.
class AjustesPage extends StatelessWidget {
  const AjustesPage({
    super.key,
    required this.vault,
    required this.onChangeFolder,
  });
  final Vault vault;
  final VoidCallback onChangeFolder;

  @override
  Widget build(BuildContext context) {
    Widget seccion(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Text(t.toUpperCase(), style: anton(size: 16, color: Ruido.sangre)),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('AJUSTES')),
      body: ListView(
        children: [
          seccion('Carpeta de notas'),
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(vault.fs.label),
            subtitle: Text(
              'Chispa lee y escribe aquí. Tu sincronizador (Drive, Syncthing…) la mantiene al día.',
              style: elite(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  onChangeFolder();
                },
                icon: const Icon(Icons.drive_file_move_outline),
                label: const Text('Cambiar carpeta…'),
              ),
            ),
          ),
          seccion('Transcripción'),
          if (dictadoDisponible)
            ListTile(
              leading: const Icon(Icons.mic_none),
              title: const Text('Reconocedor de voz del sistema'),
              subtitle: Text(
                'Sin conexión, en el teléfono. Para mejor puntuación, transcribe de nuevo con Whisper desde el escritorio.',
                style: elite(),
              ),
            )
          else
            FutureBuilder(
              future: Whisper.detectar(),
              builder: (_, s) {
                final w = s.data;
                return ListTile(
                  leading: Icon(
                    w == null ? Icons.mic_off_outlined : Icons.mic_none,
                  ),
                  title: Text(
                    s.connectionState != ConnectionState.done
                        ? 'Buscando whisper.cpp…'
                        : w == null
                        ? 'whisper.cpp no está instalado'
                        : 'whisper.cpp · ${w.modelo.split('/').last}',
                  ),
                  subtitle: Text(
                    w == null
                        ? 'Instala whisper-cli y ffmpeg, y pon un modelo ggml-*.bin en ${Whisper.carpetaModelos}.'
                        : 'Transcribe los audios de la carpeta en este equipo.',
                    style: elite(),
                  ),
                );
              },
            ),
          seccion('Acerca de'),
          ListTile(
            leading: const Icon(Icons.bolt),
            title: const Text('Chispa'),
            subtitle: Text(
              'Hecho por Tildea · tildea.mx\nCódigo abierto, licencia MIT.',
              style: elite(),
            ),
          ),
        ],
      ),
    );
  }
}
