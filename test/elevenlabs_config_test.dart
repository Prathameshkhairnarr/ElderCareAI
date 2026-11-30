import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:eldercare_ai/config/api_config.dart';

void main() {
  test('ApiConfig supports elevenlabsofficial.com elk_live_ key', () {
    dotenv.testLoad(
      fileInput: '''
ELEVENLABS_API_KEY=elk_live_dummy_test_key_for_unit_tests_only
ELEVENLABS_BASE_URL=https://elevenlabsofficial.com
''',
    );

    expect(ApiConfig.isElevenLabsEnabled, isTrue);
    expect(ApiConfig.isElevenLabsProxy, isTrue);
    expect(
      ApiConfig.elevenLabsEndpoint(false),
      equals('https://elevenlabsofficial.com/v1/tts'),
    );
  });
}
