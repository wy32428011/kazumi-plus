import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:kazumi/bean/widget/bangumi_avatar.dart';
import 'package:kazumi/modules/characters/character_item.dart';
import 'package:kazumi/pages/info/character_page.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class CharacterCard extends StatelessWidget {
  const CharacterCard({
    super.key,
    required this.characterItem,
  });

  final CharacterItem characterItem;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final relation = characterItem.relation.trim();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      child: Material(
        color: tokens.surface1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: tokens.hairline, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 4,
          ),
          leading: BangumiAvatar(imageUrl: characterItem.avator.grid),
          title: Text(
            characterItem.name,
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
            style: TextStyle(
              color: tokens.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: characterItem.actorList.isNotEmpty
              ? Text(
                  characterItem.actorList[0].name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: tokens.textSecondary, fontSize: 12.5),
                )
              : null,
          trailing: relation.isEmpty
              ? null
              : Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 3.5,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.accentSoft,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: tokens.accentBorder, width: 0.8),
                  ),
                  child: Text(
                    relation,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: tokens.accent,
                    ),
                  ),
                ),
          onTap: () {
            showAdaptiveBottomSheet<void>(
              context: context,
              builder: (context) {
                return CharacterPage(
                  characterID: characterItem.id,
                  characterName: characterItem.name,
                  characterRelation: characterItem.relation,
                  actorNames: characterItem.actorList
                      .map((actor) => actor.name.trim())
                      .where((name) => name.isNotEmpty)
                      .toSet()
                      .toList(),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
