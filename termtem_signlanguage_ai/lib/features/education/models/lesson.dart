import 'package:flutter/material.dart';

/// Data model for a single lesson unit in the Education feature.
///
/// Previously embedded inside `lib/screens/education_screen.dart`.
/// Extracted here so it can be shared between [EducationScreen] and
/// [PracticeModal] without circular imports.
class Lesson {
  final String id;
  final String title;
  final String description;
  final String category;
  final String level;
  double get progress => stepsDone / totalSteps;
  final int stepsDone;
  final int totalSteps;
  final bool isLocked;
  final String? unlockText;
  final IconData icon;

  Lesson({
    required this.title,
    required this.description,
    required this.category,
    required this.level,
    required this.id,
    required this.stepsDone,
    required this.totalSteps,
    this.isLocked = false,
    this.unlockText,
    required this.icon,
  });

  // Only the presentation belongs here. Go supplies titles, totals and the
  // current user's completed step count every time Education is opened.
  factory Lesson.fromJson(Map<String, dynamic> data) {
    final id = data['id'] as String;
    final (description, level, icon) = switch (id) {
      'greetings' => (
        'Practice polite greetings and thanks.',
        'Beginner',
        Icons.waving_hand,
      ),
      'family' => (
        'Learn how to refer to family members.',
        'Beginner',
        Icons.family_restroom,
      ),
      'food' => (
        'Essential signs for ordering at a restaurant.',
        'Intermediate',
        Icons.restaurant,
      ),
      'directions' => (
        'How to ask for and give directions.',
        'Intermediate',
        Icons.map,
      ),
      'medical' => ('Signs for emergencies.', 'Critical', Icons.local_hospital),
      _ => ('Practice this topic.', 'Practice', Icons.sign_language),
    };
    final steps = data['steps_done'] as int;
    final total = data['total_steps'] as int;
    if (total <= 0 || steps < 0 || steps > total) {
      throw const FormatException('Invalid progress');
    }
    return Lesson(
      id: id,
      title: data['title'] as String,
      category: data['category'] as String,
      description: description,
      level: level,
      icon: icon,
      stepsDone: steps,
      totalSteps: total,
    );
  }
}
