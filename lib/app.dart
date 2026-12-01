import 'package:material_ui/material_ui.dart';

import 'ui/home_page.dart';

class EmgApp extends StatelessWidget {
  const EmgApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'sEMG Monitor',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      home: const EmgHomePage(),
    );
  }
}
