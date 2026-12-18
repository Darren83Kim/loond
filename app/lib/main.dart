import 'package:flutter/material.dart';

import 'ads/ads_init.dart';
import 'ads/interstitial_ad_manager.dart';
import 'analytics/analytics_service.dart';
import 'theme/app_theme.dart';
import 'ui/app_root.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // google-services.json이 없으면(CI·테스트 등) 내부에서 no-op으로 전환되며
  // 절대 throw하지 않는다.
  await AnalyticsService.init();
  await initializeMobileAds();
  InterstitialAdManager.instance.preload();
  runApp(const LoondApp());
}

class LoondApp extends StatelessWidget {
  const LoondApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '로온드',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      home: const AppRoot(),
    );
  }
}
