import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warmmemo/core/utils/meaning_memory_copy.dart';

void main() {
  test('MeaningMemoryCopy uses Chinese copy for zh locales', () {
    final copy = MeaningMemoryCopy.forLocale(const Locale('zh', 'TW'));

    expect(copy.title, '意義與回憶');
    expect(copy.storyPrompt, '他們的人生說出什麼故事？');
    expect(copy.copyButton, '複製意義與回憶');
    expect(
      copy.labeledSections(
        lifeStory: '溫柔照顧家人',
        purpose: '',
        matteredTo: '家人',
        memories: '',
      ),
      ['他們的人生說出什麼故事？\n溫柔照顧家人', '他們的人生對誰很重要？\n家人'],
    );
  });

  test('MeaningMemoryCopy uses English copy for non-zh locales', () {
    final copy = MeaningMemoryCopy.forLanguageCode('en');

    expect(copy.title, 'Meaning & Memory');
    expect(copy.storyPrompt, 'What story did their life tell?');
    expect(copy.copyButton, 'Copy Meaning & Memory');
    expect(
      copy.labeledSections(
        lifeStory: 'A steady life',
        purpose: 'Family',
        matteredTo: '',
        memories: 'Sunday breakfast',
      ),
      [
        'What story did their life tell?\nA steady life',
        'What gave them purpose?\nFamily',
        'What memories should not be forgotten?\nSunday breakfast',
      ],
    );
  });

  test('localized publication disclosure and memory prompts remain consistent', () {
    final zh = MeaningMemoryCopy.forLanguageCode('ZH');
    final en = MeaningMemoryCopy.forLocale(const Locale('en'));
    expect(zh.publicDisclosure, contains('勾選'));
    expect(en.publicDisclosure, contains('Only fields you select'));
    for (final copy in [zh, en]) {
      expect(copy.introPrimary, isNotEmpty);
      expect(copy.introSecondary, isNotEmpty);
      expect(copy.helper, isNotEmpty);
      expect(copy.copiedMessage, isNotEmpty);
      expect(copy.noContentMessage, isNotEmpty);
      expect(copy.storyHelper, isNotEmpty);
      expect(copy.purposeHelper, isNotEmpty);
      expect(copy.matteredToHelper, isNotEmpty);
      expect(copy.memoriesHelper, isNotEmpty);
      expect(copy.lifeStoryLabel, isNotEmpty);
      expect(copy.purposeLabel, isNotEmpty);
      expect(copy.matteredToLabel, isNotEmpty);
      expect(copy.memoriesLabel, isNotEmpty);
      expect(
        copy.labeledSections(
          lifeStory: '  ',
          purpose: '\n',
          matteredTo: ' ',
          memories: '',
        ),
        isEmpty,
      );
    }
  });
}
