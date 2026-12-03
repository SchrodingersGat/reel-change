import "package:flutter/material.dart";
import "package:flutter/services.dart";

import "package:reel_change/ui/spinning_logo.dart";
import "package:reel_change/inventree/inventree_repository.dart";
import "package:reel_change/inventree/models.dart";
import "package:reel_change/ui/theme.dart";
import "package:reel_change/workflow/load_workflow.dart";

enum StatusKind { ok, warning, error, info }

Color statusColor(BuildContext context, StatusKind kind) => switch (kind) {
  StatusKind.ok => StatusColors.ok,
  StatusKind.warning => StatusColors.warning,
  StatusKind.error => StatusColors.error,
  StatusKind.info => Theme.of(context).colorScheme.primary,
};

IconData statusIcon(StatusKind kind) => switch (kind) {
  StatusKind.ok => Icons.check_circle,
  StatusKind.warning => Icons.warning_amber_rounded,
  StatusKind.error => Icons.error,
  StatusKind.info => Icons.info,
};

/// A coloured status block: always icon + title word + text, never colour alone.
///
/// Panels with detail (a [message] or [child]) can be collapsed to the title
/// by tapping it. Informational panels (ok / info) start collapsed; warnings
/// and errors start expanded. Pass [initiallyExpanded] to override.
class StatusPanel extends StatefulWidget {
  const StatusPanel({
    super.key,
    required this.kind,
    required this.title,
    this.message = "",
    this.child,
    this.large = false,
    this.initiallyExpanded,
  });

  final StatusKind kind;
  final String title;
  final String message;
  final Widget? child;
  final bool large;

  /// Whether the detail starts shown (default: only for warnings and errors).
  final bool? initiallyExpanded;

  bool get _defaultExpanded =>
      initiallyExpanded ??
      (kind == StatusKind.warning || kind == StatusKind.error);

  @override
  State<StatusPanel> createState() => _StatusPanelState();
}

class _StatusPanelState extends State<StatusPanel> {
  late bool _expanded = widget._defaultExpanded;

  @override
  void didUpdateWidget(StatusPanel old) {
    super.didUpdateWidget(old);
    // A different status (e.g. a new scan result) starts in its default state.
    if (old.kind != widget.kind ||
        old.title != widget.title ||
        old.message != widget.message) {
      _expanded = widget._defaultExpanded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool large = widget.large;
    final Color color = statusColor(context, widget.kind);
    final bool hasDetail = widget.message.isNotEmpty || widget.child != null;
    final bool showDetail = hasDetail && _expanded;

    final Widget header = Row(
      children: [
        Icon(
          statusIcon(widget.kind),
          color: Colors.white,
          size: large ? 32 : 24,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            widget.title,
            style: TextStyle(
              fontSize: large ? 20 : 16,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
        ),
        if (hasDetail)
          Icon(
            _expanded ? Icons.expand_less : Icons.expand_more,
            color: Colors.white,
            size: 24,
          ),
      ],
    );

    return Material(
      color: color,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: hasDetail ? () => setState(() => _expanded = !_expanded) : null,
        child: Semantics(
          button: hasDetail,
          expanded: hasDetail ? _expanded : null,
          child: Padding(
            padding: EdgeInsets.all(large ? 16 : 12),
            child: DefaultTextStyle.merge(
              style: const TextStyle(color: Colors.white),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  header,
                  if (showDetail && widget.message.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      widget.message,
                      style: const TextStyle(fontSize: 14, color: Colors.white),
                    ),
                  ],
                  if (showDetail && widget.child != null) ...[
                    const SizedBox(height: 8),
                    widget.child!,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A data problem that must be fixed in InvenTree. Shows where to fix it.
class DataIssuePanel extends StatelessWidget {
  const DataIssuePanel({super.key, required this.issue, required this.server});

  final DataIssue issue;
  final String server;

  @override
  Widget build(BuildContext context) {
    final String url = issue.webPath.isEmpty ? "" : "$server${issue.webPath}";

    return StatusPanel(
      kind: StatusKind.error,
      large: true,
      title: "DATA ERROR: ${issue.title.toUpperCase()}",
      message: issue.detail,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            "This reel cannot be used until the data is fixed in InvenTree.",
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          if (url.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      url,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Colors.black87,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: "Copy link",
                    icon: const Icon(Icons.copy, color: Colors.black87),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: url));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text("Link copied")),
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Large, clear display of an MPN.
class MpnText extends StatelessWidget {
  const MpnText(this.mpn, {super.key, this.color, this.size = 26});

  final String mpn;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) => SelectableText(
    mpn,
    style: TextStyle(
      fontFamily: "monospace",
      fontSize: size,
      fontWeight: FontWeight.bold,
      color: color ?? Theme.of(context).colorScheme.onSurface,
    ),
  );
}

class _LabelValue extends StatelessWidget {
  const _LabelValue(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    if (value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

/// The scanned part: MPN (large), manufacturer, internal part, and the scanned reel if any.
class PartSummaryCard extends StatelessWidget {
  const PartSummaryCard({
    super.key,
    required this.part,
    this.bomMatch,
    this.buildOrder,
  });

  final ResolvedPart part;

  /// Where the part is in the selected build's BOM (if a build is selected).
  final BomMatch? bomMatch;
  final BuildOrderInfo? buildOrder;

  @override
  Widget build(BuildContext context) {
    final StockItemInfo? reel = part.stockItem;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("MPN", style: Theme.of(context).textTheme.labelLarge),
            MpnText(part.manufacturerPart.mpn),
            const SizedBox(height: 8),
            _LabelValue("Manufacturer", part.manufacturerPart.manufacturerName),
            _LabelValue("Part", part.part.displayName),
            _LabelValue("IPN", part.part.ipn),
            _LabelValue("Description", part.part.description),
            if (bomMatch != null && buildOrder != null) ...[
              const Divider(height: 24),
              _LabelValue("Build", buildOrder!.displayName),
              _LabelValue("BOM ref", bomMatch!.line.reference),
              if (bomMatch!.substitute)
                _LabelValue(
                  "Substitute",
                  "for ${bomMatch!.line.part.displayName}",
                ),
            ],
            if (reel != null) ...[
              const Divider(height: 24),
              _LabelValue("Scanned reel", reel.label),
              _LabelValue("Quantity", formatQuantity(reel.quantity)),
              _LabelValue("Location", reel.locationPath),
            ],
          ],
        ),
      ),
    );
  }
}

/// Compact line showing the part being loaded (steps 2 and 3).
class ExpectedPartHeader extends StatelessWidget {
  const ExpectedPartHeader({super.key, required this.part});

  final ResolvedPart part;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text("Loading", style: Theme.of(context).textTheme.labelMedium),
        MpnText(part.manufacturerPart.mpn, size: 18),
        Text(
          [
            part.manufacturerPart.manufacturerName,
            part.part.displayName,
          ].where((s) => s.isNotEmpty).join(" · "),
          style: const TextStyle(fontSize: 13),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    ),
  );
}

/// A very large primary action button.
class BigActionButton extends StatelessWidget {
  const BigActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.color,
    this.height = 64,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Color? color;
  final double height;
  final bool busy;

  @override
  Widget build(BuildContext context) => FilledButton(
    style: FilledButton.styleFrom(
      minimumSize: Size.fromHeight(height),
      backgroundColor: color,
      textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
    ),
    onPressed: busy ? null : onPressed,
    child: busy
        ? const SizedBox(
            width: 32,
            height: 32,
            child: CircularProgressIndicator(strokeWidth: 3),
          )
        : Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 26),
                const SizedBox(width: 12),
              ],
              Flexible(child: Text(label, textAlign: TextAlign.center)),
            ],
          ),
  );
}

/// Progress through the three workflow steps, shown at the bottom of the screen.
class WorkflowProgressBar extends StatelessWidget {
  const WorkflowProgressBar({super.key, required this.step});

  final WorkflowStep step;

  static const List<String> _labels = ["Scan part", "Select reel", "Load"];

  @override
  Widget build(BuildContext context) {
    final int current = switch (step) {
      WorkflowStep.scanPart => 0,
      WorkflowStep.selectStock => 1,
      WorkflowStep.load => 2,
      WorkflowStep.done => 3,
    };

    final ColorScheme scheme = Theme.of(context).colorScheme;

    return Container(
      key: const Key("workflow-progress"),
      color: scheme.surfaceContainer,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Row(
        children: [
          for (int i = 0; i < _labels.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                label:
                    "Step ${i + 1} of 3, ${_labels[i]}, "
                    "${i < current
                        ? "complete"
                        : i == current
                        ? "current"
                        : "not started"}",
                excludeSemantics: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      height: 10,
                      decoration: BoxDecoration(
                        color: i < current
                            ? StatusColors.ok
                            : i == current
                            ? scheme.primary
                            : scheme.outlineVariant,
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        if (i < current)
                          const Icon(
                            Icons.check,
                            size: 18,
                            color: StatusColors.ok,
                          )
                        else
                          Text(
                            "${i + 1}",
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: i == current
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            _labels[i],
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: i == current
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              color: i <= current
                                  ? scheme.onSurface
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Padding for the fixed action area at the bottom of a step.
class StepActions extends StatelessWidget {
  const StepActions({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      border: Border(
        top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
    ),
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            children[i],
          ],
        ],
      ),
    ),
  );
}

/// Full-area busy indicator for a step.
class StepBusy extends StatelessWidget {
  const StepBusy({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SpinningLogo(size: 96),
        const SizedBox(height: 24),
        Text(message, style: Theme.of(context).textTheme.titleLarge),
      ],
    ),
  );
}

/// The action the user should take on this step - the same style, at the
/// top left, on every step.
class StepHeading extends StatelessWidget {
  const StepHeading({super.key, required this.title, this.instruction = ""});

  final String title;

  /// One line explaining the action (optional).
  final String instruction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          key: const Key("step-action"),
          textAlign: TextAlign.start,
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
        if (instruction.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            instruction,
            key: const Key("step-instruction"),
            textAlign: TextAlign.start,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ],
    ),
  );
}

/// Standard layout for every workflow step:
///
///   heading (action + instruction)
///   optional banner (e.g. the MPN being loaded)
///   content (scrolls)
///   fixed action buttons at the bottom
class StepLayout extends StatelessWidget {
  const StepLayout({
    super.key,
    required this.title,
    this.instruction = "",
    this.banner,
    required this.body,
    this.actions = const [],
  });

  final String title;
  final String instruction;

  /// Shown between the heading and the content (e.g. the MPN being loaded).
  final Widget? banner;

  /// The content - usually a [StepContent] (or another scrollable).
  final Widget body;

  /// Buttons in the fixed area at the bottom (none = no area).
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StepHeading(title: title, instruction: instruction),
        ?banner,
        Expanded(child: body),
        if (actions.isNotEmpty)
          // The action area (status panels + buttons) scrolls rather than
          // squeezing the content out when it has too much in it.
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: constraints.maxHeight * _maxActionsFraction,
            ),
            child: StepActions(children: actions),
          ),
      ],
    ),
  );

  /// Most of the step's height the action area may take before it scrolls.
  static const double _maxActionsFraction = 0.55;
}

/// Scrolling content area of a step, with the standard padding.
class StepContent extends StatelessWidget {
  const StepContent({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
    children: children,
  );
}
