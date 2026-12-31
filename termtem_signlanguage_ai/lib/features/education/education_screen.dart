import 'package:flutter/material.dart';

import '../../shared/widgets/termtem_header.dart';
import '../../core/theme/app_colors.dart';
import 'models/lesson.dart';
import 'practice_modal.dart';
import 'widgets/lesson_search_bar.dart';
import 'widgets/category_filter_chips.dart';
import 'widgets/featured_lesson_card.dart';
import 'widgets/lesson_grid.dart';
import '../../services/api_service.dart';
import '../../services/auth_scope.dart';
import 'widgets/motivational_bubble.dart';

/// Education feature root screen.
///
/// Manages state for search query and selected category, then delegates
/// all rendering to the feature-specific widget files in `widgets/`.
///
/// Previously located at `lib/screens/education_screen.dart` (which now
/// re-exports from here for backwards compatibility).
class EducationScreen extends StatefulWidget {
  const EducationScreen({super.key, this.api, this.onProgressSaved});
  final ApiService? api;
  final VoidCallback? onProgressSaved;

  @override
  State<EducationScreen> createState() => _EducationScreenState();
}

class _EducationScreenState extends State<EducationScreen> {
  String _searchQuery = '';
  String _selectedCategory = 'All Lessons';

  final List<String> _categories = [
    'All Lessons',
    'Basics',
    'Food',
    'Travel',
    'Emergency',
  ];

  ApiService? _api;
  List<Lesson> _allLessons = [];
  bool _busy = false;
  bool _isVisible = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Refresh server progress on each visit without resetting the search
    // query or category when the user switches tabs.
    final visible = Visibility.of(context);
    if (visible == _isVisible) return;
    _isVisible = visible;
    if (!visible) return;
    _api ??=
        widget.api ??
        ApiService(tokenProvider: AuthScope.of(context).accessToken);
    _load();
  }

  @override
  void dispose() {
    if (widget.api == null) _api?.close();
    super.dispose();
  }

  Future<void> _load({Lesson? practiced}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (practiced != null && practiced.stepsDone < practiced.totalSteps) {
        // Retries send the same count, so a double tap can't skip a step.
        await _api!.advance(practiced.id, practiced.stepsDone);
        if (!mounted) return;
        widget.onProgressSaved?.call();
        // A hidden Education tab will reload on its next visit.
        if (!_isVisible) return;
      }
      final items = (await _api!.lessons()).map(Lesson.fromJson).toList();
      if (mounted) setState(() => _allLessons = items);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is ApiException
              ? e.message
              : 'Could not sync lessons. Please retry.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openPracticeModal(Lesson lesson) {
    if (_busy || _error != null) return;
    showDialog<void>(
      context: context,
      useRootNavigator: false,
      builder: (context) => PracticeModal(
        word: lesson.title,
        category: lesson.category,
        onWordDone: () => _load(practiced: lesson),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final featured = _allLessons
        .where((item) => item.id == 'greetings')
        .firstOrNull;
    final showFeatured =
        _searchQuery.isEmpty && _selectedCategory == 'All Lessons';
    final List<Lesson> filteredLessons = _allLessons.where((lesson) {
      if (showFeatured && lesson == featured) return false;
      final matchesSearch =
          lesson.title.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          lesson.description.toLowerCase().contains(_searchQuery.toLowerCase());
      final matchesCategory =
          _selectedCategory == 'All Lessons' ||
          lesson.category == _selectedCategory;
      return matchesSearch && matchesCategory;
    }).toList();

    return Container(
      color: AppColors.background,
      child: Column(
        children: [
          const TermtemHeader(),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: 16.0,
                vertical: 24.0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LessonSearchBar(
                    onChanged: (value) => setState(() => _searchQuery = value),
                  ),
                  const SizedBox(height: 20),
                  CategoryFilterChips(
                    categories: _categories,
                    selectedCategory: _selectedCategory,
                    onCategorySelected: (category) =>
                        setState(() => _selectedCategory = category),
                  ),
                  const SizedBox(height: 24),
                  if (_busy) const LinearProgressIndicator(),
                  if (_error != null) ...[
                    Text(_error!),
                    TextButton(
                      onPressed: () => _load(),
                      child: const Text('Retry'),
                    ),
                  ],
                  if (showFeatured && featured != null) ...[
                    FeaturedLessonCard(
                      lesson: featured,
                      onTap: () => _openPracticeModal(featured),
                    ),
                    const SizedBox(height: 24),
                  ],
                  const Text(
                    'Lessons',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textDark,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (!_busy &&
                      _error == null &&
                      filteredLessons.isEmpty &&
                      !(showFeatured && featured != null))
                    const Text('No matching lessons.'),
                  LessonGrid(
                    lessons: filteredLessons,
                    onLessonTap: _openPracticeModal,
                  ),
                  const SizedBox(height: 24),
                  if (showFeatured) ...[const MotivationalBubble()],
                  const SizedBox(height: 40),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
