import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'screens_core.dart';
import 'state.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final state = BrowserState();
  runApp(NetlineApp(state: state));
  unawaited(state.init());
}

class NetlineApp extends StatelessWidget {
  const NetlineApp({super.key, required this.state});
  final BrowserState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        return MaterialApp(
          title: 'Netline',
          debugShowCheckedModeBanner: false,
          navigatorKey: state.navigatorKey,
          theme: NLColors.build(Brightness.light, state.lang),
          darkTheme: NLColors.build(Brightness.dark, state.lang),
          themeMode: state.themeMode,
          locale: Locale(state.lang),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          builder: (context, child) => Directionality(
            textDirection: state.rtl ? TextDirection.rtl : TextDirection.ltr,
            child: GlassBlurScope(
              enabled: state.glassBlur,
              // Material ancestor for every route: without it Flutter paints
              // its debug text style (yellow double underline, red titles)
              // on screens that build no Scaffold of their own.
              child: Material(
                type: MaterialType.transparency,
                child: DefaultTextStyle.merge(
                  style: const TextStyle(decoration: TextDecoration.none),
                  child: child ?? const SizedBox.shrink(),
                ),
              ),
            ),
          ),
          home: NetlineShell(state: state),
        );
      },
    );
  }
}
