import 'package:flutter_test/flutter_test.dart';
import 'package:loond/analytics/analytics_service.dart';

/// Firebase Analytics 이벤트 이름/파라미터 키 규칙:
/// 영문자 시작, [a-zA-Z0-9_], 이름 40자·키 40자 이하, 예약 접두사 금지.
final _validName = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{0,39}$');
const _reservedPrefixes = ['firebase_', 'google_', 'ga_'];
const _reservedEventNames = [
  'ad_impression',
  'app_remove',
  'first_open',
  'session_start',
  'in_app_purchase',
  'screen_view',
];

void main() {
  final events = <(String, Map<String, Object>?)>[];

  setUp(() {
    AnalyticsService.resetForTest();
    events.clear();
    AnalyticsService.debugEventSink =
        (name, params) => events.add((name, params));
  });

  tearDown(AnalyticsService.resetForTest);

  void logAll() {
    AnalyticsService.logRegionSelect(regionId: 'suwon', source: 'onboarding');
    AnalyticsService.logOnboardingComplete(audienceMode: 'resident');
    AnalyticsService.logAudienceModeChange(mode: 'traveler');
    AnalyticsService.logTabView(tab: 'discover');
    AnalyticsService.logQuickCategoryOpen(category: 'apply');
    AnalyticsService.logItemOpen(itemId: 'op-1', itemType: 'APPLY');
    AnalyticsService.logOutboundClick(
      itemId: 'op-1',
      itemType: 'APPLY',
      sourceHost: 'www.suwon.go.kr',
    );
    AnalyticsService.logBookmarkToggle(
      itemId: 'op-1',
      itemType: 'ENJOY',
      bookmarked: true,
    );
    AnalyticsService.logItemShare(itemId: 'op-1', itemType: 'DISCOVER');
    AnalyticsService.logAdShown(format: 'banner', adUnitId: 'unit-1');
  }

  test('모든 이벤트가 싱크로 전달된다', () {
    logAll();
    expect(events.map((e) => e.$1).toList(), [
      'region_select',
      'onboarding_complete',
      'audience_mode_change',
      'tab_view',
      'quick_category_open',
      'item_open',
      'outbound_click',
      'bookmark_toggle',
      'item_share',
      'ad_shown',
    ]);
  });

  test('이벤트 이름과 파라미터 키가 Firebase 규칙을 지킨다', () {
    logAll();
    for (final (name, params) in events) {
      expect(_validName.hasMatch(name), isTrue, reason: 'event name: $name');
      expect(_reservedEventNames, isNot(contains(name)));
      for (final prefix in _reservedPrefixes) {
        expect(name.startsWith(prefix), isFalse, reason: name);
      }
      for (final key in (params ?? const {}).keys) {
        expect(_validName.hasMatch(key), isTrue, reason: 'param key: $key');
        expect(key.length, lessThanOrEqualTo(40));
      }
      for (final value in (params ?? const {}).values) {
        if (value is String) {
          expect(value.length, lessThanOrEqualTo(100),
              reason: 'param value too long: $value');
        }
      }
    }
  });

  test('파라미터 내용이 기대와 일치한다', () {
    AnalyticsService.logRegionSelect(regionId: 'busan', source: 'switch');
    expect(events.single.$2, {'region_id': 'busan', 'source': 'switch'});

    events.clear();
    AnalyticsService.logBookmarkToggle(
      itemId: 'x',
      itemType: 'APPLY',
      bookmarked: false,
    );
    expect(events.single.$2,
        {'item_id': 'x', 'item_type': 'APPLY', 'bookmarked': 0});

    events.clear();
    AnalyticsService.logOutboundClick(itemId: 'x', itemType: 'APPLY');
    expect(events.single.$2, {'item_id': 'x', 'item_type': 'APPLY'});
  });

  test('outbound_click은 전체 URL이 아닌 호스트만 보낸다', () {
    AnalyticsService.logOutboundClick(
      itemId: 'x',
      itemType: 'APPLY',
      sourceHost: Uri.parse('https://www.suwon.go.kr/web/board?no=1&tok=abc')
          .host,
    );
    final params = events.single.$2!;
    expect(params['source_host'], 'www.suwon.go.kr');
    expect(params.values.join(), isNot(contains('tok=')));
  });

  test('초기화 없이(Firebase 미설정) 호출해도 예외가 없다', () {
    AnalyticsService.resetForTest();
    expect(AnalyticsService.isReady, isFalse);
    expect(logAll, returnsNormally);
  });

  test('init은 google-services 미설정 환경에서 throw하지 않는다', () async {
    AnalyticsService.resetForTest();
    TestWidgetsFlutterBinding.ensureInitialized();
    await expectLater(AnalyticsService.init(), completes);
    expect(AnalyticsService.isReady, isFalse);
  });
}
