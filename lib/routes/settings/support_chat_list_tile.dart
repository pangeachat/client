import 'package:flutter/material.dart';

import 'package:fluffychat/features/support/open_support_chat.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/widgets/matrix.dart';

class SupportChatListTile extends StatefulWidget {
  const SupportChatListTile({super.key});

  @override
  State<SupportChatListTile> createState() => SupportChatListTileState();
}

class SupportChatListTileState extends State<SupportChatListTile> {
  bool _loading = false;

  @override
  Widget build(BuildContext context) {
    final blockedUsers = Matrix.of(context).client.ignoredUsers;
    if (blockedUsers.contains(Environment.supportUserId)) {
      return SizedBox.shrink();
    }

    return ListTile(
      leading: Icon(Icons.help_outline_outlined),
      trailing: Semantics(
        label: L10n.of(context).openDM,
        child: const Icon(Icons.chat_bubble_outline),
      ),
      title: Text(L10n.of(context).chatWithSupport),
      onTap: _loading
          ? null
          : () async {
              setState(() => _loading = true);
              try {
                await openSupportChat(context);
              } finally {
                if (mounted) setState(() => _loading = false);
              }
            },
    );
  }
}
