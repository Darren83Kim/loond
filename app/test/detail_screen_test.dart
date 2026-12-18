import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:loond/ads/banner_ad_widget.dart';
import 'package:loond/analytics/analytics_service.dart';
import 'package:loond/data/bookmark_store.dart';
import 'package:loond/models/opportunity.dart';
import 'package:loond/ui/detail_screen.dart';
import 'package:loond/ui/widgets/remote_or_placeholder_image.dart';
import 'package:shared_preferences/shared_preferences.dart';

Opportunity _item({String? imageUrl}) {
  return Opportunity(
    id: 'detail-1',
    region: 'suwon',
    title: '수원화성 야경 투어',
    type: OpportunityType.discover,
    category: 'tour_spot',
    summary: '야경이 아름다운 수원화성',
    location: '수원시 팔달구',
    organization: '수원시',
    imageUrl: imageUrl,
    sourceName: 'tourapi',
    sourceUrl: 'https://example.com/detail-1',
    status: 'published',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('detail shows hero image widget and CTA', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = BookmarkStore();
    await tester.pumpWidget(
      MaterialApp(
        home: DetailScreen(
          item: _item(imageUrl: 'https://example.com/hero.jpg'),
          bookmarkStore: store,
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(RemoteOrPlaceholderImage), findsOneWidget);
    expect(find.text('수원화성 야경 투어'), findsOneWidget);
    expect(find.text('공식 원문 보기'), findsOneWidget);
    expect(find.text('공유하기'), findsOneWidget);
    expect(find.byIcon(Icons.share_outlined), findsOneWidget);
    expect(find.byTooltip('공유하기'), findsOneWidget);
    expect(find.byIcon(Icons.bookmark_border), findsOneWidget);

    const adKey = Key('detail-source-ad');
    expect(find.byKey(adKey), findsOneWidget);
    expect(find.byType(BannerAdWidget), findsOneWidget);

    final adRect = tester.getRect(find.byKey(adKey));
    final buttonRect = tester.getRect(find.text('공식 원문 보기'));
    expect(adRect.bottom, lessThanOrEqualTo(buttonRect.top));
    expect(adRect.overlaps(buttonRect), isFalse);
  });

  testWidgets('bookmark toggle updates icon and persists', (tester) async {
    final store = BookmarkStore();
    await tester.pumpWidget(
      MaterialApp(
        home: DetailScreen(
          item: _item(),
          bookmarkStore: store,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.bookmark_border), findsOneWidget);
    await tester.tap(find.byTooltip('북마크'));
    await tester.pump(); // show SnackBar without waiting for dismiss

    expect(find.byIcon(Icons.bookmark), findsOneWidget);
    expect(find.text('북마크에 저장했어요'), findsOneWidget);
    expect(await store.isBookmarked('detail-1'), isTrue);

    await tester.tap(find.byTooltip('북마크 해제'));
    await tester.pump();
    expect(find.byIcon(Icons.bookmark_border), findsOneWidget);
    expect(find.text('북마크를 해제했어요'), findsOneWidget);
    expect(await store.isBookmarked('detail-1'), isFalse);
  });

  testWidgets('apply detail has app-bar share only', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: DetailScreen(
          item: const Opportunity(
            id: 'apply-1',
            region: 'suwon',
            title: '모집 공고',
            type: OpportunityType.apply,
            category: 'notice',
            summary: '요약',
            sourceName: 'test',
            sourceUrl: 'https://example.com/apply-1',
            status: 'published',
          ),
          bookmarkStore: BookmarkStore(),
        ),
      ),
    );
    await tester.pump();

    expect(find.byTooltip('공유하기'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, '공유하기'), findsNothing);
    expect(find.text('공식 원문 보기'), findsOneWidget);
  });

  testWidgets('bookmark toggle logs bookmark_toggle analytics event',
      (tester) async {
    final events = <(String, Map<String, Object>?)>[];
    AnalyticsService.debugEventSink =
        (name, params) => events.add((name, params));
    addTearDown(AnalyticsService.resetForTest);

    await tester.pumpWidget(
      MaterialApp(
        home: DetailScreen(
          item: _item(),
          bookmarkStore: BookmarkStore(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('북마크'));
    await tester.pump();

    expect(events, hasLength(1));
    expect(events.single.$1, 'bookmark_toggle');
    expect(events.single.$2, {
      'item_id': 'detail-1',
      'item_type': 'DISCOVER',
      'bookmarked': 1,
    });
  });
}
