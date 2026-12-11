import 'package:material_ui/material_ui.dart';
import 'package:pocket_server/src/catalog.dart';
import 'package:pocket_server/src/model/minecraft_version.dart';

/// 4-step wizard for creating a new server instance (v1: MC version → runtime →
/// vanilla only → EULA).
class ServerCreationWizard extends StatefulWidget {
  final MinecraftVersionCatalog catalog;
  final String selectedVersion;
  final ValueChanged<String> onVersionAccepted;

  const ServerCreationWizard({
    required this.catalog,
    required this.selectedVersion,
    required this.onVersionAccepted,
    super.key,
  });

  @override
  State<ServerCreationWizard> createState() => _ServerCreationWizardState();
}

class _ServerCreationWizardState extends State<ServerCreationWizard> {
  int _step = 0;

  /// Version selected in step 0 dropdown (seeded from widget, allows internal changes).
  String _chosenVersion;

  /// Current version entry from catalog.
  VersionData get _entry => widget.catalog.find(_chosenVersion);

  /// EULA acceptance state.
  bool _acceptedEula = false;

  _ServerCreationWizardState() : _chosenVersion = '';

  @override
  void initState() {
    super.initState();
    _chosenVersion = widget.selectedVersion;
  }

  void _nextStep() {
    if (_step < 3) {
      setState(() => _step++);
    }
  }

  void _prevStep() {
    if (_step > 0) {
      setState(() => _step--);
    }
  }

  void _finish() {
    if (_acceptedEula) {
      Navigator.of(context).pop();
      widget.onVersionAccepted(_chosenVersion);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Create New Server'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Progress indicator
            LinearProgressIndicator(value: (_step + 1) / 4),
            const SizedBox(height: 16),

            // Step indicator dots
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (int i = 0; i < 4; i++)
                  Container(
                    width: 10,
                    height: 10,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i == _step
                          ? Theme.of(context).colorScheme.primary
                          : i < _step
                          ? Colors.green
                          : Colors.grey,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 24),

            // Step content (scrollable so tall steps like EULA fit the dialog)
            Flexible(
              child: SingleChildScrollView(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  transitionBuilder: (child, animation) =>
                      FadeTransition(opacity: animation, child: child),
                  child: KeyedSubtree(
                    key: ValueKey(_step),
                    child: _buildStepContent(),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
        if (_step > 0)
          TextButton(onPressed: _prevStep, child: const Text('Back')),
        _step < 3
            ? FilledButton(onPressed: _nextStep, child: const Text('Next'))
            : FilledButton(
                onPressed: _acceptedEula ? _finish : null,
                child: const Text('Create Server'),
              ),
      ],
    );
  }

  Widget _buildStepContent() {
    switch (_step) {
      case 0:
        return _buildStepVersionSelection();
      case 1:
        return _buildStepRuntime();
      case 2:
        return _buildStepServerType();
      case 3:
        return _buildStepEula();
      default:
        return const SizedBox.shrink();
    }
  }

  /// Step 0: MC version selection.
  Widget _buildStepVersionSelection() {
    final versionStrings =
        widget.catalog.versions.keys.map((v) => v.toString()).toList()..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Step 1: Choose Minecraft Version',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _chosenVersion,
          decoration: const InputDecoration(
            labelText: 'Minecraft version',
            border: OutlineInputBorder(),
          ),
          items: versionStrings.map((v) {
            final entry = widget.catalog.find(v);
            return DropdownMenuItem(
              value: v,
              child: Text('MC $v (JDK ${entry.jdkMajor})'),
            );
          }).toList(),
  onChanged: (v) {
            if (v != null) {
              setState(() {
                _chosenVersion = v;
              });
            }
          },
        ),
        const SizedBox(height: 8),
        Text(
          'Selected: MC $_chosenVersion (JDK ${_entry.jdkMajor})',
          style: const TextStyle(fontWeight: FontWeight.w500),
        ),
      ],
    );
  }

  /// Step 1: Show runtime suggestion.
  Widget _buildStepRuntime() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Step 2: Runtime',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.memory, color: Colors.green),
            title: Text('JDK ${_entry.jdkMajor}'),
            subtitle: Text(
              'Recommended for MC $_chosenVersion',
              style: TextStyle(color: Colors.grey[600]),
            ),
          ),
        ),
      ],
    );
  }

  /// Step 2: Server type selection (vanilla only for v1).
  Widget _buildStepServerType() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Step 3: Server Type',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.code, color: Colors.green),
            title: const Text('Vanilla Server'),
            subtitle: const Text('Official Minecraft server, unmodified'),
            trailing: const Icon(Icons.check_circle, color: Colors.green),
            onTap: () {}, // Do nothing - vanilla is the only option for v1
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'v1 includes only vanilla server (no mods/plugins).',
          style: TextStyle(color: Colors.grey[600], fontSize: 12),
        ),
      ],
    );
  }

  /// Step 3: EULA acceptance.
  Widget _buildStepEula() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Step 4: Accept EULA',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Minecraft End User License Agreement'),
                const SizedBox(height: 8),
                const Text(
                  'You are responsible for complying with the Minecraft EULA.',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 12),
                const Text(
                  'By checking the box below, you confirm you have read and agree to the',
                  style: TextStyle(fontSize: 12),
                ),
                const Text(
                  'Minecraft End User License Agreement, which can be found at:',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 4),
                const Text(
                  'https://www.minecraft.net/en-eu/eula',
                  style: TextStyle(fontSize: 12, color: Colors.blue),
                ),
                const SizedBox(height: 12),
                const Divider(),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Checkbox(
                      value: _acceptedEula,
                      onChanged: (v) =>
                          setState(() => _acceptedEula = v ?? false),
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'I accept the Minecraft EULA',
                        style: TextStyle(fontSize: 14),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
