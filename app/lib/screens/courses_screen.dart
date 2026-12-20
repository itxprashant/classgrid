import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/course_routes.dart';
import '../models/course.dart';
import '../state/explorer_catalog_provider.dart';
import '../theme/app_palette_scope.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/app_navigation.dart';
import '../widgets/common.dart';
import '../widgets/sheet_scaffold.dart';
import 'course_detail_screen.dart';
import 'course_offering_screen.dart';

const int _pageSize = 40;

/// Course catalog browser. Mirrors the web CourseExplorer: case-insensitive
/// search on code/name/instructor, department filter (first two letters of the
/// code), and incremental pagination (40 per page).
class CoursesScreen extends StatefulWidget {
  const CoursesScreen({super.key});

  @override
  State<CoursesScreen> createState() => _CoursesScreenState();
}

class _CoursesScreenState extends State<CoursesScreen> {
  final _scroll = ScrollController();
  final _searchController = TextEditingController();
  Timer? _debounce;
  String _query = '';
  String? _dept;
  String? _slot;
  double? _credits;
  int _limit = _pageSize;
  int _filteredTotal = 0;

  bool get _hasFilters => _dept != null || _slot != null || _credits != null;

  String _formatCredits(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_scroll.hasClients || _limit >= _filteredTotal) return;
    final pos = _scroll.position;
    if (!pos.hasContentDimensions) return;
    final nearEnd = pos.maxScrollExtent <= 0 || pos.pixels >= pos.maxScrollExtent - 400;
    if (!nearEnd) return;
    final next = (_limit + _pageSize).clamp(0, _filteredTotal);
    if (next == _limit) return;
    setState(() => _limit = next);
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      setState(() {
        _query = value;
        _limit = _pageSize;
      });
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<Course> _filtered(List<Course> all) {
    final q = _query.toLowerCase().trim();
    return all.where((c) {
      if (_dept != null && c.department != _dept) return false;
      if (_slot != null && (c.slot.name ?? '').trim() != _slot) return false;
      if (_credits != null && c.totalCredits != _credits) return false;
      if (q.isEmpty) return true;
      return c.courseCode.toLowerCase().contains(q) ||
          c.courseName.toLowerCase().contains(q) ||
          (c.instructor ?? '').toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _openFilters(
    List<String> depts,
    List<String> slots,
    List<double> creditOptions,
  ) async {
    String? nextDept = _dept;
    String? nextSlot = _slot;
    double? nextCredits = _credits;

    final apply = await SheetScaffold.show<bool>(
      context: context,
      initialChildSize: 0.7,
      child: StatefulBuilder(
        builder: (ctx, setSheetState) {
          AppPaletteScope.watch(ctx);
          return SheetScaffold(
            title: 'Filters',
            subtitle: Text(
              'Department, slot, and credits',
              style: AppText.sans(size: T.fs12, color: T.ink3),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  setSheetState(() {
                    nextDept = null;
                    nextSlot = null;
                    nextCredits = null;
                  });
                },
                child: const Text('Reset'),
              ),
            ],
            primaryLabel: 'Apply',
            onPrimary: () => Navigator.pop(ctx, true),
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Department',
                  style: AppText.sans(size: T.fs13, weight: FontWeight.w600, color: T.ink),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    AppFilterChip(
                      label: 'All',
                      selected: nextDept == null,
                      compact: true,
                      onTap: () => setSheetState(() => nextDept = null),
                    ),
                    for (final d in depts)
                      AppFilterChip(
                        label: d,
                        selected: nextDept == d,
                        compact: true,
                        onTap: () => setSheetState(() => nextDept = nextDept == d ? null : d),
                      ),
                  ],
                ),
                if (slots.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Slot',
                    style: AppText.sans(size: T.fs13, weight: FontWeight.w600, color: T.ink),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      AppFilterChip(
                        label: 'All',
                        selected: nextSlot == null,
                        compact: true,
                        onTap: () => setSheetState(() => nextSlot = null),
                      ),
                      for (final s in slots)
                        AppFilterChip(
                          label: s,
                          selected: nextSlot == s,
                          compact: true,
                          onTap: () => setSheetState(() => nextSlot = nextSlot == s ? null : s),
                        ),
                    ],
                  ),
                ],
                if (creditOptions.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Credits',
                    style: AppText.sans(size: T.fs13, weight: FontWeight.w600, color: T.ink),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      AppFilterChip(
                        label: 'All',
                        selected: nextCredits == null,
                        compact: true,
                        onTap: () => setSheetState(() => nextCredits = null),
                      ),
                      for (final cr in creditOptions)
                        AppFilterChip(
                          label: _formatCredits(cr),
                          selected: nextCredits == cr,
                          compact: true,
                          onTap: () => setSheetState(
                            () => nextCredits = nextCredits == cr ? null : cr,
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
    if (!mounted || apply != true) return;
    setState(() {
      _dept = nextDept;
      _slot = nextSlot;
      _credits = nextCredits;
      _limit = _pageSize;
    });
  }

  @override
  Widget build(BuildContext context) {
    AppPaletteScope.watch(context);
    final catalog = context.watch<ExplorerCatalogProvider>();

    if (catalog.loading && !catalog.isReady) {
      return const Center(child: CircularProgressIndicator());
    }
    if (catalog.error != null && !catalog.isReady) {
      return EmptyState(
        message: catalog.error!,
        icon: Icons.cloud_off_outlined,
        action: FilledButton(onPressed: catalog.load, child: const Text('Retry')),
      );
    }

    final depts = catalog.courses.map((c) => c.department).toSet().toList()..sort();
    final slots = catalog.courses
        .map((c) => (c.slot.name ?? '').trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final creditOptions = catalog.courses
        .map((c) => c.totalCredits)
        .where((cr) => cr > 0)
        .toSet()
        .toList()
      ..sort();
    final filtered = _filtered(catalog.courses);
    _filteredTotal = filtered.length;
    final cap = _limit.clamp(0, _filteredTotal);
    final visible = filtered.take(cap).toList();

    return Column(
      children: [
        PageHeader(
          eyebrow: 'Catalog',
          title: 'Courses',
          subtitle: Text(
            '${filtered.length} of ${catalog.courses.length} courses'
            '${catalog.offeredCount > 0 ? ' · ${catalog.offeredCount} this sem' : ''}',
            style: AppText.mono(size: T.fs12, color: T.ink3),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: AppSearchField(
                  controller: _searchController,
                  hint: 'Search code, name, or instructor',
                  onChanged: _onSearchChanged,
                  onClear: () => setState(() {
                    _query = '';
                    _limit = _pageSize;
                  }),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: _hasFilters ? 'Edit filters' : 'Filter by department, slot, or credits',
                onPressed: () => _openFilters(depts, slots, creditOptions),
                style: _hasFilters
                    ? IconButton.styleFrom(
                        backgroundColor: T.accentTint,
                        foregroundColor: T.accentInk,
                      )
                    : null,
                icon: const Icon(Icons.tune_rounded),
              ),
            ],
          ),
        ),
        if (_hasFilters)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (_dept != null)
                    AppFilterChip(
                      label: _dept!,
                      selected: true,
                      compact: true,
                      icon: Icons.close,
                      onTap: () => setState(() {
                        _dept = null;
                        _limit = _pageSize;
                      }),
                    ),
                  if (_slot != null)
                    AppFilterChip(
                      label: 'Slot $_slot',
                      selected: true,
                      compact: true,
                      icon: Icons.close,
                      onTap: () => setState(() {
                        _slot = null;
                        _limit = _pageSize;
                      }),
                    ),
                  if (_credits != null)
                    AppFilterChip(
                      label: '${_formatCredits(_credits!)} cr',
                      selected: true,
                      compact: true,
                      icon: Icons.close,
                      onTap: () => setState(() {
                        _credits = null;
                        _limit = _pageSize;
                      }),
                    ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        Expanded(
          child: filtered.isEmpty
              ? EmptyState(message: 'No courses match your search.', icon: Icons.search_off)
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  itemCount: visible.length + (visible.length < filtered.length ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i >= visible.length) {
                      return const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    return _courseRow(visible[i], catalog.semesterCode);
                  },
                ),
        ),
      ],
    );
  }

  Widget _courseRow(Course c, String? activeSemesterCode) {
    final semester = courseLinkSemester(c, activeSemesterCode);
    return AppCard(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      onTap: () {
        if (isValidSemesterCode(semester)) {
          pushAppRoute(
            context,
            CourseOfferingScreen(courseCode: c.courseCode, semesterCode: semester!),
          );
        } else {
          pushAppRoute(context, CourseDetailScreen(courseCode: c.courseCode));
        }
      },
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Text(c.courseCode, style: AppText.mono(size: T.fs14, weight: FontWeight.w600)),
                  if (!c.offeredThisSemester) ...[
                    const SizedBox(width: 6),
                    Pill('Not offered', tint: T.surfaceSunk, edge: T.lineStrong, ink: T.ink3),
                  ],
                  const SizedBox(width: 8),
                  Pill(c.creditStructure, tint: T.surfaceSunk, edge: T.line, ink: T.ink2),
                ]),
                const SizedBox(height: 2),
                Text(c.courseName, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: T.fs13, color: T.ink2)),
                if ((c.instructor ?? '').isNotEmpty)
                  Text(c.instructor!, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: T.fs12, color: T.ink3)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (c.slot.name != null && c.slot.name!.isNotEmpty)
            Pill(c.slot.name!, tint: T.accentTint, edge: T.accentEdge, ink: T.accentInk),
          const Icon(Icons.chevron_right, size: 18),
        ],
      ),
    );
  }
}
