import 'dart:async';
import 'dart:developer' as developer;

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// 최소 분석 이벤트 래퍼 (Firebase Analytics).
///
/// 원칙:
/// - 개인정보·사용자 입력 텍스트(검색어, 혜택 조건 값 등)는 보내지 않는다.
///   파라미터는 공개 피드의 기회 ID, 지역 ID, 화면/카테고리 이름뿐이다.
/// - Firebase 초기화 실패(google-services.json 없음 — CI·테스트·웹 등)는
///   앱 시작을 막지 않고, 이후 모든 이벤트가 조용히 no-op이 된다.
/// - 디버그 빌드는 수집을 끈다. 빌드 시
///   `--dart-define=ENABLE_ANALYTICS=false`로 완전히 끌 수 있다.
const bool analyticsEnabled =
    bool.fromEnvironment('ENABLE_ANALYTICS', defaultValue: true);

class AnalyticsService {
  static bool _ready = false;

  /// 테스트용 싱크. 설정돼 있으면 Firebase 대신 여기로 이벤트를 보낸다.
  @visibleForTesting
  static void Function(String name, Map<String, Object>? parameters)?
      debugEventSink;

  @visibleForTesting
  static bool get isReady => _ready;

  @visibleForTesting
  static void resetForTest() {
    _ready = false;
    debugEventSink = null;
  }

  /// main()에서 runApp 전에 호출. 실패해도 예외를 던지지 않는다.
  static Future<void> init() async {
    if (!analyticsEnabled) {
      developer.log('Analytics disabled by dart-define',
          name: 'AnalyticsService');
      return;
    }
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      await FirebaseAnalytics.instance
          .setAnalyticsCollectionEnabled(!kDebugMode);
      _ready = true;
      developer.log('Analytics initialized', name: 'AnalyticsService');
    } catch (error) {
      // google-services.json 미배치(공개 저장소라 커밋하지 않음)·웹·테스트 등.
      developer.log(
        'Analytics init skipped. Place android/app/google-services.json '
        'from the Firebase console to enable it. $error',
        name: 'AnalyticsService',
      );
    }
  }

  static void _log(String name, [Map<String, Object>? parameters]) {
    final sink = debugEventSink;
    if (sink != null) {
      sink(name, parameters);
      return;
    }
    if (!_ready) {
      if (kDebugMode) {
        developer.log('[noop] $name ${parameters ?? ''}',
            name: 'AnalyticsService');
      }
      return;
    }
    unawaited(
      FirebaseAnalytics.instance
          .logEvent(name: name, parameters: parameters)
          .catchError((Object error) {
        developer.log('Analytics event failed: $name $error',
            name: 'AnalyticsService');
      }),
    );
  }

  // ---- 온보딩 · 지역 퍼널 ----

  /// 지역 선택. [source]: 'onboarding'(첫 실행 게이트) | 'switch'(지역 변경).
  static void logRegionSelect({
    required String regionId,
    required String source,
  }) {
    _log('region_select', {'region_id': regionId, 'source': source});
  }

  /// 첫 실행 온보딩 완료(모드 선택까지). [audienceMode]: resident | traveler.
  static void logOnboardingComplete({required String audienceMode}) {
    _log('onboarding_complete', {'audience_mode': audienceMode});
  }

  /// 홈의 「살고 있어요 / 여행·체류 중」 토글.
  static void logAudienceModeChange({required String mode}) {
    _log('audience_mode_change', {'mode': mode});
  }

  // ---- 탐색 ----

  /// 하단 탭 전환. [tab]: home | discover | my_chance | more.
  static void logTabView({required String tab}) {
    _log('tab_view', {'tab': tab});
  }

  /// 홈 빠른 카테고리. [category]: apply | enjoy | discover | my_chance.
  static void logQuickCategoryOpen({required String category}) {
    _log('quick_category_open', {'category': category});
  }

  // ---- 기회(아이템) 참여 퍼널 ----

  /// 상세 화면 진입. [itemType]: APPLY | ENJOY | DISCOVER | BENEFIT wire 값.
  static void logItemOpen({
    required String itemId,
    required String itemType,
  }) {
    _log('item_open', {'item_id': itemId, 'item_type': itemType});
  }

  /// 「공식 원문 보기」 — 핵심 전환. URL 전체 대신 호스트만 보낸다.
  static void logOutboundClick({
    required String itemId,
    required String itemType,
    String? sourceHost,
  }) {
    _log('outbound_click', {
      'item_id': itemId,
      'item_type': itemType,
      if (sourceHost != null && sourceHost.isNotEmpty)
        'source_host': sourceHost,
    });
  }

  /// 북마크 저장/해제.
  static void logBookmarkToggle({
    required String itemId,
    required String itemType,
    required bool bookmarked,
  }) {
    _log('bookmark_toggle', {
      'item_id': itemId,
      'item_type': itemType,
      'bookmarked': bookmarked ? 1 : 0,
    });
  }

  /// 공유하기.
  static void logItemShare({
    required String itemId,
    required String itemType,
  }) {
    _log('item_share', {'item_id': itemId, 'item_type': itemType});
  }

  // ---- 광고 (EPIC 6 CTR 대비 노출 분석) ----

  /// 광고 노출. GA4 예약 이름 `ad_impression`을 피해 `ad_shown`을 쓴다.
  static void logAdShown({required String format, required String adUnitId}) {
    _log('ad_shown', {'format': format, 'ad_unit_id': adUnitId});
  }
}
