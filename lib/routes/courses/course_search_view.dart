import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/widgets/roving_focus_group.dart';
import 'package:fluffychat/routes/courses/add_course_error_message.dart';
import 'package:fluffychat/routes/courses/add_course_tile_content.dart';
import 'package:fluffychat/routes/courses/add_course_tile_list_item.dart';
import 'package:fluffychat/routes/courses/course_filter_row.dart';
import 'package:fluffychat/routes/courses/course_language_filter.dart';
import 'package:fluffychat/routes/courses/course_search_controller.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/pangea_search_bar.dart';

class CourseSearchView<T> extends StatelessWidget {
  final String title;
  final List<Widget>? actions;
  final Widget? closeButton;
  final String notFoundMessage;
  final String notFoundButtonLabel;
  final String labelText;
  final CourseSearchController<T> courseSearch;

  /// Extra filters under the language filter and search row. They stay put
  /// while the name search is open, and combine with it.
  final Widget? filters;

  const CourseSearchView({
    super.key,
    required this.title,
    required this.actions,
    required this.closeButton,
    required this.notFoundMessage,
    required this.notFoundButtonLabel,
    required this.labelText,
    required this.courseSearch,
    this.filters,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: closeButton,
        title: Text(
          title,
          style: FluffyThemes.isColumnMode(context)
              ? theme.textTheme.titleLarge
              : theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
        ),
        centerTitle: false,
        titleSpacing: 0,
        actions: actions,
      ),
      // The search row and filters scroll with the courses. Pinned above the
      // list they took the whole sheet on a phone held sideways, and no course
      // could be reached (#10258).
      body: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12.0),
        child: ListenableBuilder(
          listenable: Listenable.merge([
            courseSearch.filteredCoursesLoader,
            courseSearch.loadingMore,
          ]),
          builder: (context, _) {
            final state = courseSearch.filteredCoursesLoader.value;
            final courses = state is AsyncLoaded<List<T>> ? state.value : <T>[];
            final isLoadingMore = courseSearch.loadingMore.value;
            final nothingFound =
                state is AsyncLoaded<List<T>> &&
                courses.isEmpty &&
                !isLoadingMore &&
                courseSearch.fullyLoaded;
            final content = nothingFound
                ? const <AddCourseTileContent>[]
                : courses.map(courseSearch.courseToTileContent).toList();

            final Widget results;
            switch (state) {
              case AsyncLoading():
              case AsyncIdle():
                results = const SliverToBoxAdapter(
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.all(32.0),
                      child: CircularProgressIndicator.adaptive(),
                    ),
                  ),
                );
              case AsyncError(:final error):
                final refusal = ProtectedRefusal.fromError(error);
                final offersRetry = courseSearchOffersRetry(error);
                results = SliverToBoxAdapter(
                  child: AddCourseErrorMessage(
                    message:
                        refusal?.message(
                          L10n.of(context),
                          viewer: Matrix.of(context).client.userID,
                        ) ??
                        L10n.of(context).oopsSomethingWentWrong,
                    buttonLabel: offersRetry ? L10n.of(context).tryAgain : null,
                    onPressed: offersRetry ? courseSearch.loadMore : null,
                  ),
                );
              case AsyncLoaded():
                // An empty level is one tap from every level, which beats
                // leaving the list (#9409). Only when nothing else narrows
                // the list: with a name search or an access pill on, the
                // level may not be why it is empty.
                final level = courseSearch.levelFilter.value;
                results = nothingFound
                    ? SliverToBoxAdapter(
                        child: level != null && courseSearch.levelAloneNarrows
                            ? AddCourseErrorMessage(
                                message: L10n.of(
                                  context,
                                ).noCoursesAtLevel(level.title(context)),
                                buttonLabel: L10n.of(context).showAllLevels,
                                onPressed: () =>
                                    courseSearch.setLevelFilter(null),
                              )
                            : AddCourseErrorMessage(
                                message: notFoundMessage,
                                buttonLabel: notFoundButtonLabel,
                                onPressed: () =>
                                    courseSearch.onNotFound(context),
                              ),
                      )
                    : SliverList.separated(
                        separatorBuilder: (_, _) => const SizedBox(height: 8.0),
                        // The last item is the list's footer.
                        itemCount: content.length + 1,
                        itemBuilder: (context, index) {
                          if (index < content.length) {
                            return AddCourseTileListItem(
                              content: content[index],
                              onTap: () => courseSearch.onSelect(
                                courses[index],
                                context,
                              ),
                              rovingId: '$index',
                            );
                          }
                          if (!isLoadingMore && courseSearch.fullyLoaded) {
                            return const SizedBox.shrink();
                          }
                          return SizedBox(
                            height: 60,
                            child: Center(
                              child: isLoadingMore
                                  ? const CircularProgressIndicator.adaptive()
                                  : TextButton(
                                      onPressed: courseSearch.loadMore,
                                      child: Text(L10n.of(context).loadMore),
                                    ),
                            ),
                          );
                        },
                      );
            }

            const gap = SliverToBoxAdapter(child: SizedBox(height: 20.0));
            // The group and the search row keep their place in the tree
            // through every state, so a load never remounts the search field.
            return RovingFocusGroup(
              ids: [for (var i = 0; i < content.length; i++) '$i'],
              child: CustomScrollView(
                controller: courseSearch.scrollController,
                slivers: [
                  // Kept in the semantics tree while scrolled away: on web
                  // the search field's input would otherwise leave the DOM
                  // and drop what was typed.
                  SliverEnsureSemantics(
                    sliver: SliverToBoxAdapter(
                      child: ValueListenableBuilder(
                        valueListenable: courseSearch.searchingNotifier,
                        builder: (context, searching, _) {
                          final languageOrSearch =
                              // The toggle button below stays mounted while the bar
                              // opens, and the filter<->bar swap is immediate. On web
                              // with the semantics tree on, removing a node near the
                              // field AFTER it is focused (an unmounting just-clicked
                              // button, an AnimatedSwitcher dropping its faded-out
                              // child) makes Blink drop the field's focus, leaving a
                              // bar that swallows keystrokes (#8581).
                              searching
                              ? PangeaSearchBar(
                                  controller: courseSearch.searchController,
                                  labelText: labelText,
                                  autofocus: true,
                                  focusNode: courseSearch.focusNode,
                                  suffixIcon: IconButton(
                                    icon: Icon(Icons.close),
                                    tooltip: L10n.of(context).closeSearch,
                                    onPressed: courseSearch.stopSearching,
                                  ),
                                )
                              : ListenableBuilder(
                                  listenable: Listenable.merge([
                                    courseSearch.targetLanguageFilter,
                                    courseSearch.lockedTargetLanguage,
                                  ]),
                                  builder: (context, _) {
                                    final locked =
                                        courseSearch.lockedTargetLanguage.value;
                                    if (locked != null) {
                                      final l10n = L10n.of(context);
                                      return Text(
                                        l10n.courseLanguageLockedTo(
                                          locked.getDisplayName(l10n),
                                        ),
                                        style: theme.textTheme.bodyMedium,
                                      );
                                    }
                                    return CourseLanguageFilter(
                                      value: courseSearch
                                          .targetLanguageFilter
                                          .value,
                                      onChanged:
                                          courseSearch.setTargetLanguageFilter,
                                    );
                                  },
                                );
                          final searchToggle = IconButton(
                            icon: Icon(Icons.search),
                            tooltip: L10n.of(context).search,
                            isSelected: searching,
                            onPressed: searching
                                ? courseSearch.stopSearching
                                : courseSearch.startSearching,
                          );
                          // The level menu stays mounted while the name
                          // search is open, for the same focus reason as the
                          // toggle, and so a level that is narrowing the
                          // search stays in view.
                          return ValueListenableBuilder(
                            valueListenable: courseSearch.levelFilter,
                            builder: (context, level, _) => CourseFilterRow(
                              languageOrSearch: languageOrSearch,
                              level: level,
                              onLevelChanged: courseSearch.setLevelFilter,
                              searchToggle: searchToggle,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  gap,
                  if (filters != null) ...[
                    SliverToBoxAdapter(child: filters),
                    gap,
                  ],
                  results,
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Whether a failed course search offers Try again. A Protected course's
/// control refusal stays refused until the teacher changes it, so retrying
/// offers nothing; a transient failure, the server's `unavailable` included,
/// keeps it.
bool courseSearchOffersRetry(Object? error) {
  final refusal = ProtectedRefusal.fromError(error);
  return refusal == null || refusal.control == 'unavailable';
}
