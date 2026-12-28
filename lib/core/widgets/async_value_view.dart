import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../errors/app_failure.dart';
import 'state_views.dart';

/// Shows loading, error and empty states for an [AsyncValue], then the data.
class AsyncValueView<T> extends StatelessWidget {
  const AsyncValueView({
    super.key,
    required this.value,
    required this.builder,
    this.onRetry,
    this.isEmpty,
    this.emptyBuilder,
    this.loadingLabel = 'Loading...',
  });

  final AsyncValue<T> value;
  final Widget Function(BuildContext context, T data) builder;
  final VoidCallback? onRetry;
  final bool Function(T data)? isEmpty;
  final WidgetBuilder? emptyBuilder;
  final String loadingLabel;

  @override
  Widget build(BuildContext context) {
    return value.when(
      skipLoadingOnRefresh: true,
      loading: () => LoadingView(label: loadingLabel),
      error: (error, _) =>
          ErrorView(failure: mapError(error), onRetry: onRetry),
      data: (data) {
        if (isEmpty != null && isEmpty!(data)) {
          return emptyBuilder?.call(context) ??
              const EmptyView(
                icon: Icons.inbox_outlined,
                title: 'Nothing here yet',
                message: 'There is no data to show.',
              );
        }
        return builder(context, data);
      },
    );
  }
}
