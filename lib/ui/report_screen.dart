import 'package:flutter/material.dart';
import 'package:trainer_engine/trainer_engine.dart';

import '../data/dates.dart';
import '../data/models.dart';
import '../data/store.dart';
import 'widgets.dart';

/// Post-set summary built from [ExerciseAnalyzer.endSet].
class ReportScreen extends StatelessWidget {
  final ExerciseDefinition exercise;
  final TechniqueAnalysis report;
  final Exercise? logExercise;
  const ReportScreen({super.key, required this.exercise, required this.report, this.logExercise});

  bool get _canLog =>
      logExercise != null &&
      report.repetitionCount > 0 &&
      (logExercise!.kind == ExerciseKind.weightReps || logExercise!.kind == ExerciseKind.bodyweight);

  Future<void> _logSet(BuildContext context) async {
    final store = StoreScope.read(context);
    final ex = logExercise!;
    final last = store.lastSetFor(ex.id);
    final ctrl = TextEditingController(text: last != null && last.weight > 0 ? fmtNum(last.weight) : '');
    final weight = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ex.kind == ExerciseKind.bodyweight ? 'Dodatkowy ciężar (kg)' : 'Ciężar (kg)'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(helperText: '${report.repetitionCount} powtórzeń z analizy'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Anuluj')),
          FilledButton(onPressed: () => Navigator.pop(ctx, parseNum(ctrl.text) ?? 0), child: const Text('Zapisz')),
        ],
      ),
    );
    if (weight == null || !context.mounted) return;
    store.addSet(exerciseId: ex.id, date: dateKey(today()), weight: weight, reps: report.repetitionCount);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Seria zapisana w dzisiejszym treningu')));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final r = report;
    return Scaffold(
      appBar: AppBar(title: Text('Podsumowanie: ${exercise.name}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              if (r.holdCount > 0 || r.holdMs > 0) ...[
                _Stat('Czas w pozycji', '${(r.holdMs / 1000).toStringAsFixed(0)} s'),
                _Stat('Utrzymań', '${r.holdCount}'),
                if (r.longestHoldMs > 0) _Stat('Najdłużej', '${(r.longestHoldMs / 1000).toStringAsFixed(0)} s'),
              ] else
                _Stat('Powtórzenia', '${r.repetitionCount}'),
              if (r.partialRepetitions > 0) _Stat('Niepełne', '${r.partialRepetitions}'),
              if (exercise.evaluationRules.isNotEmpty) ...[
                // Experimental profiles intentionally hide the numeric score.
                if (!r.experimental) _Stat('Ocena techniki', r.averageTechniqueScore?.toString() ?? '–'),
                _Stat('Pewność analizy', '${(r.analysisConfidence * 100).round()}%'),
                _Stat('Oceniono parametrów', '${(r.measurableRatio * 100).round()}%'),
              ],
              if (r.consistency != null) _Stat('Powtarzalność', '${r.consistency}'),
            ],
          ),
          if (r.detectedErrors.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Card(
                color: Colors.orange.shade900.withValues(alpha: 0.35),
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.error_outline),
                  title: const Text('Najczęstszy błąd'),
                  subtitle: Text('${r.detectedErrors.first.label} — ${r.detectedErrors.first.count}×'),
                ),
              ),
            ),
          if (r.experimental || r.profileVersion != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Profil: ${r.profileVersion ?? exercise.id}${r.experimental ? ' (eksperymentalny — progi niezweryfikowane)' : ''}',
                style: TextStyle(color: context.shade(0.6), fontSize: 12),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Analiza: ${r.processingMetrics.framesAnalysed}/${r.processingMetrics.framesReceived} klatek, '
              '${r.processingMetrics.effectiveFps.toStringAsFixed(1)} fps, '
              'silnik ${r.processingMetrics.meanEngineMs.toStringAsFixed(1)} ms (p95 ${r.processingMetrics.p95EngineMs.toStringAsFixed(1)} ms)'
              '${r.processingMetrics.meanInferenceMs != null ? ', ML Kit ${r.processingMetrics.meanInferenceMs!.toStringAsFixed(0)} ms' : ''}',
              style: TextStyle(color: context.shade(0.6), fontSize: 12),
            ),
          ),
          if (_canLog) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              icon: const Icon(Icons.save),
              label: Text('Zapisz w treningu: ${r.repetitionCount} powt.'),
              onPressed: () => _logSet(context),
            ),
          ],
          if (r.detectedErrors.isNotEmpty) ...[
            const SizedBox(height: 20),
            const Text('Wykryte błędy', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            for (final e in r.detectedErrors)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.warning_amber, color: e.maxSeverity == Severity.high ? Colors.red : Colors.orange),
                title: Text(e.label),
                subtitle: Text(
                    '${e.correction}\n${e.repIndices.isEmpty ? 'Podczas utrzymania pozycji' : 'Powtórzenia: ${e.repIndices.join(', ')}'}'),
              ),
          ],
          if (r.recommendations.isNotEmpty) ...[
            const SizedBox(height: 20),
            const Text('Zalecenia', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            for (final s in r.recommendations) Padding(padding: const EdgeInsets.only(top: 6), child: Text('• $s')),
          ],
          const SizedBox(height: 20),
          for (final s in r.safetyNotes)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(s, style: TextStyle(color: context.shade(0.54), fontSize: 12)),
            ),
          const SizedBox(height: 24),
          OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Wróć')),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final String label, value;
  const _Stat(this.label, this.value);

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(color: context.shade(0.7))),
              Text(value, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
            ],
          ),
        ),
      );
}
