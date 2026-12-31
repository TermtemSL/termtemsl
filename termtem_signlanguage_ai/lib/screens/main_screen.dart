import 'package:flutter/material.dart';

import '../shared/widgets/termtem_navigation_bar.dart';
import '../features/chat/chat_screen.dart';
import '../features/education/education_screen.dart';
import '../features/home/home_screen.dart';
import '../features/translate/translate_screen.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _selectedIndex = 0;
  int _progressRevision = 0;
  final _visited = <int>{0};

  void _select(int index) {
    if (index == _selectedIndex) return;
    setState(() {
      _selectedIndex = index;
      _visited.add(index);
    });
  }

  void _onProgressSaved() {
    // A learner can return to Home before Education's save finishes.
    // In that case Home may already have fetched the previous total.
    if (_selectedIndex == 0) setState(() => _progressRevision++);
  }

  @override
  Widget build(BuildContext context) {
    final screens = [
      HomeScreen(onSelect: _select, progressRevision: _progressRevision),
      const TranslateScreen(),
      const ChatScreen(),
      EducationScreen(onProgressSaved: _onProgressSaved),
    ];

    return Scaffold(
      backgroundColor: const Color(0xFFF9F9F9),

      // Replacing the body used to dispose the old tab and lose its result.
      // IndexedStack keeps each visited tab's State until this session ends.
      // Empty slots defer work like loading Education until the first visit.
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          for (var i = 0; i < screens.length; i++)
            if (_visited.contains(i))
              TickerMode(enabled: i == _selectedIndex, child: screens[i])
            else
              const SizedBox.shrink(),
        ],
      ),
      bottomNavigationBar: TermtemNavigationBar(
        selectedIndex: _selectedIndex,
        onSelect: _select,
      ),
    );
  }
}
