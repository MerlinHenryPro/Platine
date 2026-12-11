import 'package:flutter_test/flutter_test.dart';
import 'package:platine/services/metadata_service.dart';

void main() {
  test('guess', () {
    var g = MetadataService.guess('03 - Daft Punk - Get Lucky (Official Video)');
    expect(g.artist, 'Daft Punk');
    expect(g.title, 'Get Lucky');
    g = MetadataService.guess('Stromae_Alors on danse [Clip Officiel]');
    expect(g.artist, null);
    expect(g.title, 'Stromae Alors on danse');
    g = MetadataService.guess('Angèle – Balance ton quoi (Lyrics)');
    expect(g.artist, 'Angèle');
    expect(g.title, 'Balance ton quoi');
  });
}
