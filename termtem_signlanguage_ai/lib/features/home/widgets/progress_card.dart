import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../services/api_service.dart';
import '../../../services/auth_scope.dart';
import '../../education/models/lesson.dart';

/// Derive totals from the signed-in learner's rows. Storing an additional
/// percentage or XP balance would let it drift out of sync with Education.
class ProgressCard extends StatefulWidget {
  const ProgressCard({super.key});

  @override
  State<ProgressCard> createState() => _ProgressCardState();
}

class _ProgressCardState extends State<ProgressCard> {
  ApiService? _api;
  Future<List<Lesson>>? _lessons;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Home stays mounted while the learner practices in Education. Fetch
    // the new totals on return, even if the old request already finished.
    if (!Visibility.of(context)) {
      _lessons = null;
      return;
    }
    _api ??= ApiService(tokenProvider: AuthScope.of(context).accessToken);
    _lessons ??= _api!.lessons().then(
      (data) => data.map(Lesson.fromJson).toList(),
    );
  }

  @override
  void dispose() {
    _api?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppCard(
    padding: const EdgeInsets.all(24),
    child: FutureBuilder<List<Lesson>>(
      future: _lessons,
      builder: (context, snapshot) {
        final lessons = snapshot.data ?? [];
        final total = lessons.fold<int>(
          0,
          (sum, item) => sum + item.totalSteps,
        );
        final done = lessons.fold<int>(0, (sum, item) => sum + item.stepsDone);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'YOUR PROGRESS',
              style: TextStyle(
                fontWeight: FontWeight.w900,
                letterSpacing: 1,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(height: 12),
            if (snapshot.hasError)
              const Text(
                'Lesson progress is unavailable. You can still translate videos.',
              )
            else if (snapshot.connectionState != ConnectionState.done)
              const LinearProgressIndicator()
            else if (total == 0)
              const Text('No lessons available yet.')
            else ...[
              Text(
                '$done of $total practice steps',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: done / total,
                minHeight: 8,
                borderRadius: BorderRadius.circular(12),
              ),
            ],
          ],
        );
      },
    ),
  );
}
