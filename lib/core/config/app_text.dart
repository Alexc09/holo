// On-screen wording in assets/text/app_en.arb (how to edit it:
// assets/text/README.md). The file is in Flutter's ARB format, the one
// gen_l10n reads, so the keys and `{placeholders}` carry over when holo moves
// its wording there; until then [AppText] reads it at startup like every
// editable file.

import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;

import 'config_file.dart';

const appTextAsset = 'assets/text/app_en.arb';

/// Every file this part reads at startup (see lib/config_files.dart).
final List<ConfigFile> appTextConfigFiles = [(asset: appTextAsset, read: readAppText)];

/// Each message the code shows, with the placeholders it fills and the
/// wording used when the file lacks it.
const appTextMessages = <String, ({List<String> placeholders, String fallback})>{
  'transcribeAgainKeptTitle': (placeholders: ['title'], fallback: 'Couldn’t transcribe {title} again'),
  'transcribeAgainKept': (placeholders: [], fallback: 'Your old transcript is kept.'),
  // A speech model past its models.json `endsOn` day.
  'modelEnded': (placeholders: ['month'], fallback: 'Ended {month}'),
  'speechModelEnded': (placeholders: ['provider'], fallback: '{provider} ended this model'),
  'speechModelEndedPick': (placeholders: [], fallback: 'Pick another speech model.'),
  'changeSpeechModel': (placeholders: [], fallback: 'Change model'),
  'transcribeAgainTitle': (placeholders: [], fallback: 'Transcribe again?'),
  'transcribeAgainMessage': (
    placeholders: ['title'],
    fallback: 'This makes a new transcript for “{title}”. Your chat and your own tags stay.'
  ),
  'transcribeAgainNames': (placeholders: [], fallback: 'Speaker names don’t carry over.'),
  'transcribeAgainButton': (placeholders: [], fallback: 'Transcribe again'),
  'transcribeOnly': (placeholders: [], fallback: 'Transcribe only'),
  'transcribeAndSummarize': (placeholders: [], fallback: 'Transcribe and summarize'),
  'summaryFromEarlier': (placeholders: [], fallback: 'Made from the earlier transcript.'),
  'summarizeAgain': (placeholders: [], fallback: 'Summarize again'),
  'askPickTooLong': (placeholders: ['model'], fallback: '1 more picked was too long for {model}'),
  'askPicksTooLong': (placeholders: ['count', 'model'], fallback: '{count} more picked were too long for {model}'),
  'askPickOverCap': (placeholders: ['limit'], fallback: '1 more picked didn’t fit in Ask’s {limit}-token limit'),
  'askPicksOverCap': (placeholders: ['count', 'limit'], fallback: '{count} more picked didn’t fit in Ask’s {limit}-token limit'),
  'noSpeechFound': (placeholders: [], fallback: 'No speech found'),
  'passagePlay': (placeholders: [], fallback: 'Play this passage'),
  'passageStop': (placeholders: [], fallback: 'Stop'),
  // iPhone: holo reloads in place after a restore (it can't restart itself).
  'restoreConfirmIphone': (
    placeholders: [],
    fallback: 'Everything on this phone, every voice profile included, will be replaced with the backup. holo '
        'reloads afterwards so it can show it.'
  ),
  'restoreDoneIphone': (placeholders: [], fallback: 'holo reloads to show your backup.'),
  // Restore refused, or stopped before anything was replaced.
  'restoreWhileModelDownloads': (placeholders: [], fallback: 'Can’t restore while a phone model downloads'),
  'waitOrPauseModelDownload': (
    placeholders: [],
    fallback: 'Wait until it’s done, or pause it in Settings › Local inference'
  ),
  'restoreNewRecording': (placeholders: [], fallback: 'Can’t restore: a new recording was added'),
  'restoreNewRecordingSub': (placeholders: [], fallback: 'Restore again if the backup should replace it too'),
  'restoreDatabaseUnreadable': (
    placeholders: [],
    fallback: 'The backup’s library couldn’t be read. Try another backup.'
  ),
  // The restore failed and the old library couldn't be put back yet.
  'restoreNotUndone': (
    placeholders: ['button'],
    fallback: 'holo couldn’t put your library back the way it was yet. Tap {button} and it tries again. '
        'Your recordings’ audio files are still on this phone.'
  ),
  'stillCopyingPicked': (placeholders: [], fallback: 'Still copying the file you picked'),
  'restoreStartsWhenCopied': (placeholders: [], fallback: 'The restore starts once it’s copied'),
  'tryAgainWhenDone': (placeholders: [], fallback: 'Try again when it’s done'),
  // Restore: the backup picked a moment ago is being copied into holo's cache.
  'copyingPickedTitle': (placeholders: [], fallback: 'Copying the file you picked…'),
  'copyingPickedMessage': (
    placeholders: [],
    fallback: 'holo copies the backup before it reads it. A big file takes a while. Nothing has changed yet.'
  ),
  'copyingPickedProgress': (placeholders: ['copied', 'total'], fallback: '{copied} of {total}'),
  // Settings › Storage & backup: a size above 0 that rounds to 0 MB.
  'underOneMb': (placeholders: [], fallback: 'under 1 MB'),
  'storageModels': (placeholders: ['size'], fallback: 'AI models {size}'),
  'storageRemoveModels': (placeholders: [], fallback: 'You can also remove AI models in Local inference.'),
  // Settings › Custom models: only one of the two prices filled in.
  'enterBothPrices': (
    placeholders: [],
    fallback: 'Enter both prices, or leave both blank. For a free one, enter 0.'
  ),
  // A picked file (import, Restore, settings or voice file) that couldn't be
  // copied into holo's cache (DocumentPicker).
  'transcribePartUncut': (
    placeholders: ['from', 'to'],
    fallback: 'Couldn’t cut the audio from {from} to {to} into a part for upload, so nothing was sent. '
        'The file may be damaged there.'
  ),
  'pickNoSpaceTitle': (placeholders: [], fallback: 'Not enough free space on this phone'),
  'pickNoSpaceSub': (
    placeholders: ['needed', 'free'],
    fallback: 'The file you picked needs {needed} and {free} is free. Free up space, then pick it again.'
  ),
  'pickNoSpaceSubUnknown': (
    placeholders: [],
    fallback: 'holo copies a file you pick before using it. Free up space, then pick it again.'
  ),
  'pickCopyFailedTitle': (placeholders: [], fallback: 'Couldn’t copy the file you picked'),
  'pickCopyFailedSub': (
    placeholders: ['name'],
    fallback: 'holo couldn’t read “{name}” from where it’s stored. Try again, or save it on this phone first.'
  ),
  'pickCopyFailedSubUnknown': (
    placeholders: [],
    fallback: 'holo couldn’t read it from where it’s stored. Try again, or save it on this phone first.'
  ),
  // Transcribe or Retry on an import holo was closed in the middle of.
  'importCutOff': (
    placeholders: [],
    fallback: 'holo was closed while importing this file, so its audio is cut off. '
        'Delete this recording and import the file again.'
  ),
  // A Stop with no audio in the file.
  'recordingNotSaved': (placeholders: [], fallback: 'Couldn’t save the recording'),
  'nothingRecorded': (placeholders: [], fallback: 'Nothing was recorded.'),
  // Resume tapped during a call.
  'microphoneBusy': (placeholders: [], fallback: 'The microphone is in use'),
  'microphoneBusySub': (placeholders: [], fallback: 'Recording goes on by itself when it’s free again.'),
  'reloadHolo': (placeholders: [], fallback: 'Reload holo'),
  // iPhone: recordings always stay in holo's own storage (recordingsFolderFixed).
  'recordingsFolderIphone': (
    placeholders: [],
    fallback: 'Inside holo’s own storage. On iPhone, holo always keeps recordings here.'
  ),
  'reloadBlockedTitle': (placeholders: [], fallback: 'Can’t reload while recording'),
  'reloadBlockedSub': (placeholders: [], fallback: 'Stop the recording first'),
  'voiceProfilesPickHint': (
    placeholders: [],
    fallback: 'Before transcribing, tick the saved people who speak in it. holo uses their voices to match audio.'
  ),
  'cloudModelsOnly': (placeholders: [], fallback: 'Only for cloud AI models.'),
  'awsReviewNeeded': (placeholders: [], fallback: 'Needs AWS review data retention turned on in this AWS region'),
  'awsReviewNeededTitle': (placeholders: [], fallback: 'Bedrock needs AWS review turned on'),
  'awsReviewNeededDetail': (
    placeholders: [],
    fallback: 'This model runs only when your AWS account has AWS review data retention turned on in the selected '
        'region. Turn it on with AWS’s Data Retention API, then tap Retry, or pick another model.'
  ),
  'localModelGreedyRefused': (
    placeholders: ['model'],
    fallback: '{model} can’t run on this phone with the settings it was tested with, so holo didn’t run it. '
        'Trying again won’t help: pick a cloud model for this job in Settings › Models & defaults.'
  ),
  // iPhone: local AI (LocalLlm.swift: low_memory, takeStoppedJob; no GPU yet).
  'localModelLowMemory': (
    placeholders: ['model'],
    fallback: 'Not enough free memory on this iPhone for {model}. Close other apps and try again, or use a cloud model.'
  ),
  'localJobStoppedTitle': (placeholders: [], fallback: 'Last local AI job didn’t finish'),
  'localJobStoppedSub': (
    placeholders: ['model'],
    fallback: 'holo closed while {model} was running. Try again, or use a cloud model.'
  ),
  'localJobStoppedSubPhoneOnly': (
    placeholders: ['model'],
    fallback: 'holo closed while {model} was running. Try again, or switch Where AI runs to Both (Settings › Models & defaults) to use a cloud model.'
  ),
  'gpuNotOnIphone': (placeholders: [], fallback: 'Not available on iPhone yet. Tags, gists and summaries run on the CPU.'),
  'localInferenceRowIphone': (placeholders: [], fallback: 'Phone models and CPU'),
  'phoneSpeakersFirst': (placeholders: [], fallback: 'Download speaker detection first'),
  'phoneModelsMissing': (placeholders: ['models'], fallback: 'Download {models} first, in Settings › Local inference.'),
  'phoneDownloadAddsSpeakers': (placeholders: ['size'], fallback: 'Also downloads speaker detection · {size} in all'),
  'phoneSpeakersMissed': (
    placeholders: [],
    fallback: 'Couldn’t tell the speakers apart, so everyone is Speaker A. Transcribe again to retry.'
  ),
  'voiceNamesMissed': (
    placeholders: [],
    fallback: 'holo couldn’t check the whole recording for the people you picked, so names may be missing. '
        'Rename the speakers yourself, or transcribe again to retry.'
  ),
  'phoneSpeakersNeededHelp': (
    placeholders: [],
    fallback: 'Download both speaker models above first. Phone transcription needs them.'
  ),
  // Where AI runs (1.1.8, 2026-11-22): free per-job picks in Both.
  'aiPlaceBoth': (placeholders: [], fallback: 'Both'),
  'aiModeNowBoth': (placeholders: [], fallback: 'AI mode is now Both, so local or cloud models can be used'),
  'wherePhoneSub': (
    placeholders: [],
    fallback: 'Transcripts, speakers, tags and summaries. Nothing leaves this phone, so no chat or Ask.'
  ),
  'whereBothSub': (placeholders: [], fallback: 'Pick the phone or the cloud for each job. Chat and Ask use the cloud.'),
  'phoneOnlyLockTitle': (placeholders: [], fallback: 'AI runs on this phone only'),
  'phoneOnlyLockBody': (
    placeholders: [],
    fallback: 'Nothing leaves this phone, so cloud summaries, chat and Ask are off. Switch to Both to use cloud models.'
  ),
  'phoneOnlyChatLockBody': (
    placeholders: [],
    fallback: 'Local models don’t support chat. Nothing leaves this phone, so chat and Ask are off. Switch to Both '
        'to use a cloud model.',
  ),
  'phoneOnlyChatNote': (placeholders: [], fallback: 'Local models don’t support chat.'),
  'switchToBoth': (placeholders: [], fallback: 'Switch to Both'),
  'switchToBothTitle': (placeholders: [], fallback: 'Switch to Both?'),
  'switchToBothPhoneModel': (
    placeholders: ['model'],
    fallback: '{model} runs on this phone. To use it, Where AI runs changes from In the cloud to Both, so local or '
        'cloud models can be used.'
  ),
  'switchToBothCloudAudio': (
    placeholders: ['model', 'provider'],
    fallback: '{model} runs in the cloud: this job will send the recording’s audio to {provider}. To use it, '
        'Where AI runs changes from On this phone to Both, so local or cloud models can be used.'
  ),
  'switchToBothCloudTranscript': (
    placeholders: ['model', 'provider'],
    fallback: '{model} runs in the cloud: this job will send the transcript to {provider}. To use it, '
        'Where AI runs changes from On this phone to Both, so local or cloud models can be used.'
  ),
  // Stop transcribing and Transcribe with… (recording page, 2026-11-22).
  'stopTranscribing': (placeholders: [], fallback: 'Stop transcribing'),
  'stoppingTranscription': (placeholders: [], fallback: 'Stopping…'),
  'transcriptionStopped': (placeholders: [], fallback: 'Transcription stopped'),
  'recordingKept': (placeholders: [], fallback: 'The recording is kept.'),
  'partStillCharged': (placeholders: ['provider'], fallback: 'The part already sent is still charged by {provider}.'),
  'partsStillCharged': (
    placeholders: ['count', 'provider'],
    fallback: 'The {count} parts sent are still charged by {provider}.'
  ),
  'allPartsStillCharged': (
    placeholders: ['provider'],
    fallback: 'All parts were sent and are charged by {provider}.'
  ),
  'transcribeWith': (placeholders: [], fallback: 'Transcribe with…'),
  'transcribeWithNote': (placeholders: [], fallback: 'Also becomes the default in Settings › Models & defaults.'),
  'transcribeWithHint': (placeholders: [], fallback: 'Long-press to pick the model'),
  // The Summary tab's summary written on the phone (1.1.8, 2026-11-22).
  'phoneSummaryLine': (placeholders: ['model'], fallback: 'Written on this phone · {model}'),
  'phoneSummaryOfferTitle': (placeholders: [], fallback: 'Summarize on this phone'),
  'phoneSummaryOfferNoKey': (placeholders: ['key', 'minutes'], fallback: 'No {key} yet, so the phone can write the summary: an overview and key points, no decisions or action items. About {minutes}; it may have mistakes.'),
  'phoneSummaryOfferPhoneOnly': (placeholders: ['minutes'], fallback: 'AI runs on this phone only, so the phone can write the summary: an overview and key points, no decisions or action items. About {minutes}; it may have mistakes.'),
  'phoneSummaryReplaces': (placeholders: [], fallback: 'It replaces this summary.'),
  // A job's cloud model has no key in Both (Summary tab, Suggest tags).
  'providerKeyName': (placeholders: ['provider'], fallback: '{provider} key'),
  'customModelKeyName': (placeholders: ['model'], fallback: 'key for {model}'),
  'missingKeyTitle': (placeholders: ['key'], fallback: 'No {key} yet'),
  'tagsNoKey': (placeholders: ['model'], fallback: 'Tags and gists use {model}, which needs this key.'),
  'tagsNoKeyPhone': (placeholders: ['model', 'phoneModel'], fallback: 'Tags and gists use {model}, which needs this key. Or the phone can suggest tags for this recording with {phoneModel}: free, and nothing leaves the phone. Your Tags and gists model stays {model}.'),
  'tagsNoKeyPhoneAll': (placeholders: ['model', 'phoneModel'], fallback: 'Tags and gists use {model}, which needs this key. Or the phone can suggest tags for these recordings with {phoneModel}: free, and nothing leaves the phone. Your Tags and gists model stays {model}.'),
  'tagOnThisPhone': (placeholders: [], fallback: 'Tag on this phone'),
  'phoneSummaryModelNeeded': (placeholders: ['model'], fallback: 'Summaries on this phone need {model}. Download it once in Settings › Local inference.'),
  'phoneSummaryModelOnItsWay': (placeholders: ['model', 'status'], fallback: '{model}, the model it uses, is on its way ({status}).'),
  'phoneSummaryWriting': (placeholders: ['step', 'time'], fallback: '{step} · {time}. On this phone; it keeps going if you leave this page.'),
  'phoneSummaryWaiting': (placeholders: [], fallback: 'Waiting for the phone'),
  'phoneSummaryPart': (placeholders: ['part', 'parts'], fallback: 'Part {part} of {parts}'),
  'phoneSummaryOverviewStep': (placeholders: [], fallback: 'Overview'),
  'phoneSummaryFailed': (placeholders: [], fallback: 'Something went wrong on the phone'),
  'phoneSummaryNotice': (placeholders: [], fallback: 'Summarizing on this phone…'),
  'phoneSummaryNoticeStep': (placeholders: ['step'], fallback: 'Summarizing on this phone · {step}…'),
  // Save to phone remembers its folder; Import settings keeps the Recordings folder (2026-11-23).
  'saveToFolderAgain': (placeholders: ['folder'], fallback: 'Save to {folder} again'),
  'pickAnotherFolder': (placeholders: [], fallback: 'Pick another folder'),
  'saveFolderFailed': (placeholders: ['folder'], fallback: 'Couldn’t save to {folder}'),
  'savedInFolder': (placeholders: ['folder'], fallback: 'In {folder}'),
  'saveFolderUnreachable': (placeholders: [], fallback: 'holo can’t open that folder any more. Pick another folder, or use Share.'),
  'shareFailed': (placeholders: [], fallback: 'Couldn’t open the share sheet'),
  // iPhone: the recording Live Activity (Android's notification wording).
  'recordingActivityTitle': (placeholders: [], fallback: 'Taking notes...'),
  'recordingActivityPause': (placeholders: [], fallback: 'Pause'),
  'recordingActivityResume': (placeholders: [], fallback: 'Resume'),
  'recordingActivityStop': (placeholders: [], fallback: 'Stop'),
  'recordingActivityDelete': (placeholders: [], fallback: 'Discard'),
  'recordingActivityPaused': (placeholders: ['time'], fallback: 'Paused  {time}'),
  // A recording saved in pieces (recording_pieces.dart).
  'recordingPiecesKept': (
    placeholders: [],
    fallback: 'Its audio is kept. holo will try to put it together again the next time it opens.'
  ),
  'recordingPiecesNoSpace': (
    placeholders: ['size'],
    fallback: 'The phone is full. Its audio is kept: free up {size}, then open holo again.'
  ),
  'recordingRecoveredTitle': (placeholders: ['length', 'title'], fallback: 'Recovered {length} of {title}'),
  'recordingRecoveredLostEnd': (
    placeholders: ['minutes'],
    fallback: 'holo was closed while recording, so up to the last {minutes} min were lost.'
  ),
  'recordingRecoveredWhole': (placeholders: [], fallback: 'holo was closed before it finished saving. Nothing was lost.'),
  'recordingJoinFailedTitle': (placeholders: ['title'], fallback: 'Couldn’t put {title} back together'),
  'setupDoneFoldersSpoken': (
    placeholders: [],
    fallback: 'New recordings are saved to Default. Change it in Settings, or manage folders with the Open library button on Home.'
  ),
  'setupDoneFoldersStyleSpoken': (
    placeholders: [],
    fallback:
        'New recordings are saved to Default with the standard summary style. Change either in Settings, or manage folders with the Open library button on Home.'
  ),
  'aiNotesLanguage': (placeholders: [], fallback: 'Language for AI notes'),
  'aiNotesLanguageHelp': (
    placeholders: [],
    fallback: 'Summaries, gists and new tags are written in this language. Tags from your list stay as you wrote them.'
  ),
  'aiNotesLanguageSame': (placeholders: [], fallback: 'AI notes and new tags follow each recording'),
  'aiNotesLanguageLocalCant': (placeholders: ['model'], fallback: '{model} can’t write it'),
  'aiNotesLanguageLocalFallback': (
    placeholders: ['model', 'language'],
    fallback: '{model} can’t write {language}, so local summaries, gists and tags follow each recording.'
  ),
  'aiNotesLanguageLocalTags': (placeholders: ['model'], fallback: '{model} doesn’t follow this for new tags yet.'),
  'aiNotesLanguageSaved': (placeholders: [], fallback: 'Language for AI notes saved'),
  'tagsAndGists': (placeholders: [], fallback: 'Tags and gists'),
  'autoTagHelp': (placeholders: [], fallback: 'Adds up to 5 tags and a gist using your Tags and gists model.'),
  'autoTagHelpPhone': (placeholders: [], fallback: 'Adds up to 5 tags and a gist on this phone.'),
  'declinedPhoneSpeechTags': (
    placeholders: [],
    fallback: 'holo will still transcribe and tag on this phone. Summaries and Ask stay off, because they need to '
        'send data to an AI provider.',
  ),
  'declinedPhoneSpeech': (
    placeholders: [],
    fallback: 'holo will still transcribe on this phone. Tags, summaries and Ask stay off, because they need to send '
        'data to an AI provider.',
  ),
  'declinedPhoneSpeechTagsSummary': (
    placeholders: [],
    fallback: 'holo will still transcribe, tag and summarize on this phone. Ask stays off, because it needs to send '
        'data to an AI provider.',
  ),
  'declinedPhoneSpeechSummary': (
    placeholders: [],
    fallback: 'holo will still transcribe and summarize on this phone. Tags and Ask stay off, because they need to '
        'send data to an AI provider.',
  ),
  'declinedPhoneSummary': (
    placeholders: [],
    fallback: 'Recording still works, and holo can still summarize on this phone. Transcripts and Ask stay off, '
        'because they need to send data to an AI provider.',
  ),
  'importSettingsMessage': (
    placeholders: [],
    fallback: 'Your models, tags, prompts, theme and folders are replaced with the ones in the file. API keys and '
        'the Recordings folder are not changed.'
  ),
  'tagPromptCloudNote': (placeholders: [], fallback: 'Used by cloud models only.'),
  'tagPromptCloudNoteLocal': (placeholders: [], fallback: 'Used by cloud models only. Local models use the Local tagging prompt below.'),
  'localLongRecordingsLabel': (placeholders: [], fallback: 'Tags on long recordings'),
  'localLongWhole': (placeholders: [], fallback: 'Whole recording'),
  'localLongWholeSub': (placeholders: [], fallback: 'The default · tags each part of about 15 minutes, then combines them'),
  'localLongFirst': (placeholders: [], fallback: 'First 15 minutes only'),
  'localLongFirstSub': (placeholders: [], fallback: 'Faster · tags only about the first 15 minutes'),
  'localLongRecordingsNote': (placeholders: [], fallback: 'Only for tags and gists made on this phone. Summaries always read the whole recording. First 15 minutes only is faster, but can miss later topics, most on recordings of 3 hours or more and in Chinese.'),
  'localTagPromptLabel': (placeholders: [], fallback: 'Local tagging prompt · Local model'),
  'localTagPromptTitle': (placeholders: [], fallback: 'Local tagging prompt'),
  'localTagPromptNote': (placeholders: [], fallback: 'What the local model is asked when it tags a recording on this phone, and each part of a long one. Its default follows Let AI suggest new tags. Cloud models use the Tagging prompt above.'),
  'localTagPromptWarning': (placeholders: ['model'], fallback: '{model} learned the default prompt. Changing it can make local tags and gists worse. Reset to default anytime.'),
  'localSummaryPromptLabel': (placeholders: [], fallback: 'Local summary prompt · Local model'),
  'localSummaryPromptTitle': (placeholders: [], fallback: 'Local summary prompt'),
  'localSummaryPromptWarning': (placeholders: ['model'], fallback: '{model} learned the default prompt. Changing it can make local summaries worse. Reset to default anytime.'),
  // Long local tag jobs: part progress and Stop (1.1.9, M8).
  'taggingPart': (placeholders: ['part', 'parts'], fallback: 'Tagging part {part} of {parts}'),
  'taggingPartNotice': (placeholders: ['title', 'part', 'parts'], fallback: 'Tagging {title} · part {part} of {parts}'),
  'taggingMerging': (placeholders: [], fallback: 'Combining the parts'),
  'taggingMergingNotice': (placeholders: ['title'], fallback: 'Tagging {title} · combining the parts'),
  'stopTagging': (placeholders: [], fallback: 'Stop tagging'),
  'stoppingTagging': (placeholders: [], fallback: 'Stopping…'),
  'stopSummarizing': (placeholders: [], fallback: 'Stop summarizing'),
  // An answer on its way (chat and Ask).
  'thinking': (placeholders: [], fallback: 'Thinking'),
  'thinkingSeconds': (placeholders: ['seconds'], fallback: 'Thinking · {seconds} s'),
  'thinkingMinutes': (placeholders: ['minutes', 'seconds'], fallback: 'Thinking · {minutes} min {seconds} s'),
  // holo's notification while a cloud model works (Android).
  'answeringNotice': (placeholders: [], fallback: 'Answering your question…'),
  'stopAnswering': (placeholders: [], fallback: 'Stop'),
  'suggestingTagsNotice': (placeholders: [], fallback: 'Suggesting tags…'),
  'cloudRequestNotice': (placeholders: [], fallback: 'Waiting for the AI model’s answer…'),
  'finishingStoppedTranscription': (placeholders: [], fallback: 'Finishing the stopped transcription first…'),
  'tagsDeclined': (
    placeholders: [],
    fallback: 'The model declined to answer. Pick another Tags and gists model in Settings › Models & defaults.'
  ),
  'taggingStopped': (placeholders: [], fallback: 'Tagging stopped'),
  'taggingStoppedKept': (placeholders: [], fallback: 'The recording keeps its tags.'),
  'tagsInterrupted': (
    placeholders: [],
    fallback: 'Tagging stopped because holo was closed while it worked. Your tags didn’t change.'
  ),
  'tagsInterruptedHintGpu': (
    placeholders: [],
    fallback: 'Phones often close apps to free memory. Tags on the GPU (Settings › Local inference) or a cloud model use less of it.'
  ),
  'tagsInterruptedHintCloud': (
    placeholders: [],
    fallback: 'Phones often close apps to free memory. A cloud model for tags uses less of it.'
  ),
  'tagsInterruptedHintGpuPhoneOnly': (
    placeholders: [],
    fallback: 'Phones often close apps to free memory. Tags on the GPU (Settings › Local inference) use less of it.'
  ),
  'tagsInterruptedHintCloudPhoneOnly': (
    placeholders: [],
    fallback: 'Phones often close apps to free memory. A cloud model for tags uses less of it, once Where AI runs is Both (Settings › Models & defaults).'
  ),
  'gpuModelFellBackTitle': (placeholders: ['model'], fallback: '{model} moved to the CPU'),
  'gpuModelFellBackSub': (
    placeholders: [],
    fallback: 'Its run on the GPU failed on this phone. Other local models still use the GPU.'
  ),
  'gpuModelFellBackLine': (
    placeholders: ['model'],
    fallback: '{model} runs on the CPU: its run on the GPU failed on this phone. Other local models still use the GPU.'
  ),
  'localModelUpdateAvailable': (placeholders: [], fallback: 'Update available'),
  'localModelUpdateFailed': (placeholders: ['error'], fallback: 'Update failed: {error}'),
  'localModelUpdate': (placeholders: [], fallback: 'Update'),
  'localModelUpdateSemantic': (placeholders: ['model', 'size'], fallback: 'Update {model}, {size}'),
  'tagsInterruptedRetag': (placeholders: [], fallback: 'Retag'),
  'tagsInterruptedDismiss': (placeholders: [], fallback: 'Dismiss'),
  'jobStoppedAppClosed': (placeholders: [], fallback: 'Stopped when the app closed. Tap Retry to start again.'),
  'retagProgress': (placeholders: ['done', 'total'], fallback: 'Re-tagging recordings… {done} of {total}'),
  'retagPartProgress': (
    placeholders: ['recording', 'total', 'part', 'parts'],
    fallback: 'Re-tagging recordings… {recording} of {total} · part {part} of {parts}'
  ),
  'retagMergeProgress': (
    placeholders: ['recording', 'total'],
    fallback: 'Re-tagging recordings… {recording} of {total} · combining the parts'
  ),
  'stopRetag': (placeholders: [], fallback: 'Stop re-tagging'),
  'retagStopped': (placeholders: ['done', 'total'], fallback: 'Stopped. {done} of {total} re-tagged; the rest keep their tags.'),
  'stopPreparing': (placeholders: [], fallback: 'Stop preparing'),
  'stoppingPreparing': (placeholders: [], fallback: 'Stopping…'),
  'preparingStoppingCloud': (placeholders: [], fallback: 'Stopping… recordings already sent finish first'),
  'preparingStopped': (
    placeholders: ['done', 'total'],
    fallback: 'Stopped. {done} of {total} prepared; the rest can be prepared later.'
  ),
  'prepareConfirmPhone': (
    placeholders: ['model'],
    fallback: '{model} reads each transcript on this phone and saves a one-line gist. Nothing is sent, and it’s free.'
  ),
  'prepareConfirmPhoneTime': (
    placeholders: ['model', 'duration'],
    fallback: '{model} reads each transcript on this phone and saves a one-line gist. Nothing is sent, and it’s free. '
        'It takes {duration} in all.'
  ),
  'retagLocalEstimate': (
    placeholders: ['duration'],
    fallback: 'Runs locally, one recording at a time: {duration} in all. It’s free.'
  ),
};

/// The messages, read from the file.
abstract final class AppText {
  /// Settings › Prompts › the cloud Tagging prompt's note: without the Local
  /// tagging prompt box, and with it.
  static String get tagPromptCloudNote => _fill('tagPromptCloudNote', const {});

  static String get tagPromptCloudNoteLocal => _fill('tagPromptCloudNoteLocal', const {});

  /// Settings › Local inference › Long recordings: the menu's label, its two
  /// choices with their lines, and the note under it.
  static String get localLongRecordingsLabel => _fill('localLongRecordingsLabel', const {});

  static String get localLongWhole => _fill('localLongWhole', const {});

  static String get localLongWholeSub => _fill('localLongWholeSub', const {});

  static String get localLongFirst => _fill('localLongFirst', const {});

  static String get localLongFirstSub => _fill('localLongFirstSub', const {});

  static String get localLongRecordingsNote => _fill('localLongRecordingsNote', const {});

  /// Settings › Prompts › Local tagging prompt: label, editor title, note,
  /// and the warning when a model trained on the default ([model], its pack
  /// name) runs an edited prompt.
  static String get localTagPromptLabel => _fill('localTagPromptLabel', const {});

  static String get localTagPromptTitle => _fill('localTagPromptTitle', const {});

  static String get localTagPromptNote => _fill('localTagPromptNote', const {});

  static String localTagPromptWarning(String model) => _fill('localTagPromptWarning', {'model': model});

  /// Settings › Prompts › Local summary prompt (was "Phone summary prompt"):
  /// label, editor title and the same warning for summaries.
  static String get localSummaryPromptLabel => _fill('localSummaryPromptLabel', const {});

  static String get localSummaryPromptTitle => _fill('localSummaryPromptTitle', const {});

  static String localSummaryPromptWarning(String model) => _fill('localSummaryPromptWarning', {'model': model});

  /// Toast when Transcribe again ends without a new transcript; [title] is
  /// the recording's name already in quotes (JobNotifications.quote).
  static String transcribeAgainKeptTitle(String title) => _fill('transcribeAgainKeptTitle', {'title': title});

  static String get transcribeAgainKept => _fill('transcribeAgainKept', const {});

  /// ⋮ › Transcribe again's confirm: the title, the message ([title] is the
  /// recording's name, without quotes) and the one button.
  static String get transcribeAgainTitle => _fill('transcribeAgainTitle', const {});

  /// A speech model its provider has switched off ([month] "Feb 2027"): the
  /// menus' notice, then what a transcription with it says and its button.
  static String modelEnded(String month) => _fill('modelEnded', {'month': month});

  static String speechModelEnded(String provider) => _fill('speechModelEnded', {'provider': provider});

  static String get speechModelEndedPick => _fill('speechModelEndedPick', const {});

  static String get changeSpeechModel => _fill('changeSpeechModel', const {});

  static String transcribeAgainMessage(String title) => _fill('transcribeAgainMessage', {'title': title});

  /// Added to that message when the recording has named speakers.
  static String get transcribeAgainNames => _fill('transcribeAgainNames', const {});

  static String get transcribeAgainButton => _fill('transcribeAgainButton', const {});

  /// Its two buttons over a summary a cloud AI can remake: keep the summary,
  /// or make a new one.
  static String get transcribeOnly => _fill('transcribeOnly', const {});

  static String get transcribeAndSummarize => _fill('transcribeAndSummarize', const {});

  /// The Summary tab's line over a summary Transcribe only kept, and its
  /// button.
  static String get summaryFromEarlier => _fill('summaryFromEarlier', const {});

  static String get summarizeAgain => _fill('summarizeAgain', const {});

  /// Ask across recordings: after "Read 2 of 12 recordings" when picks were
  /// left out because, with the others, they didn't fit the model's input
  /// limit ([model] is its name): one pick, or [count] of them.
  static String askPickTooLong(String model) => _fill('askPickTooLong', {'model': model});

  static String askPicksTooLong(int count, String model) =>
      _fill('askPicksTooLong', {'count': '$count', 'model': model});

  /// The same when Ask's own limit (app.json `maxPickTokens`, which [limit]
  /// gives as "200,000") was the smaller one.
  static String askPickOverCap(String limit) => _fill('askPickOverCap', {'limit': limit});

  static String askPicksOverCap(int count, String limit) =>
      _fill('askPicksOverCap', {'count': '$count', 'limit': limit});

  /// Home's row for a recording whose transcript has no words in it, as the
  /// notification says.
  static String get noSpeechFound => _fill('noSpeechFound', const {});

  /// Save voice › a speaker's passages: the screen-reader label of the ▶
  /// next to each passage, and of its ■ while that passage plays.
  static String get passagePlay => _fill('passagePlay', const {});

  static String get passageStop => _fill('passageStop', const {});

  /// iPhone, Settings › Storage & backup › Restore from backup: the confirm
  /// (Android's says holo restarts).
  static String get restoreConfirmIphone => _fill('restoreConfirmIphone', const {});

  /// iPhone, "Restore complete": the line under it and its one button.
  static String get restoreDoneIphone => _fill('restoreDoneIphone', const {});

  /// Restore refused while a phone model downloads: the toast's title and
  /// line (no full stop: the page adds "Nothing was changed").
  static String get restoreWhileModelDownloads => _fill('restoreWhileModelDownloads', const {});
  static String get waitOrPauseModelDownload => _fill('waitOrPauseModelDownload', const {});

  /// Restore stopped: a recording was added while the backup was prepared,
  /// and the backup would have replaced it unseen.
  static String get restoreNewRecording => _fill('restoreNewRecording', const {});
  static String get restoreNewRecordingSub => _fill('restoreNewRecordingSub', const {});

  /// "Couldn't restore": the backup's database is damaged.
  static String get restoreDatabaseUnreadable => _fill('restoreDatabaseUnreadable', const {});

  /// "Couldn't restore" when the old library couldn't be put back either;
  /// [button] is the button under it ("Restart holo").
  static String restoreNotUndone(String button) => _fill('restoreNotUndone', {'button': button});

  /// Settings › Storage & backup: Restore or Import settings tapped while the
  /// file picked a moment ago is still being copied into holo's cache.
  static String get stillCopyingPicked => _fill('stillCopyingPicked', const {});

  /// Its line when that file is the backup being restored.
  static String get restoreStartsWhenCopied => _fill('restoreStartsWhenCopied', const {});

  /// Its line when it is another file (a settings file).
  static String get tryAgainWhenDone => _fill('tryAgainWhenDone', const {});

  /// Restore from backup: the dialog while the picked file is copied into
  /// holo's cache (a 1.2 GB file takes about 10 s), with Cancel.
  static String get copyingPickedTitle => _fill('copyingPickedTitle', const {});

  /// Its line.
  static String get copyingPickedMessage => _fill('copyingPickedMessage', const {});

  /// Under its bar: "300 MB of 1.20 GB".
  static String copyingPickedProgress(String copied, String total) =>
      _fill('copyingPickedProgress', {'copied': copied, 'total': total});

  /// Settings › Storage & backup: a size above 0 that rounds to 0 MB.
  static String get underOneMb => _fill('underOneMb', const {});

  /// The same line: what the phone's AI models take ("2.07 GB").
  static String storageModels(String size) => _fill('storageModels', {'size': size});

  /// The low-storage note's end when AI models are on the phone.
  static String get storageRemoveModels => _fill('storageRemoveModels', const {});

  /// Custom models: only one of the two prices filled in.
  static String get enterBothPrices => _fill('enterBothPrices', const {});

  /// A transcription that stopped before sending anything: one part of the
  /// recording ("10:00" to "20:00") couldn't be cut out for upload.
  static String transcribePartUncut(String from, String to) =>
      _fill('transcribePartUncut', {'from': from, 'to': to});

  /// Toast: a picked file couldn't be copied into holo's cache because the
  /// phone is full (DocumentPicker).
  static String get pickNoSpaceTitle => _fill('pickNoSpaceTitle', const {});

  /// Its line, with the sizes when the phone reported them ("1.20 GB", "300 MB").
  static String pickNoSpaceSub(String needed, String free) =>
      _fill('pickNoSpaceSub', {'needed': needed, 'free': free});

  /// Its line when the size isn't known.
  static String get pickNoSpaceSubUnknown => _fill('pickNoSpaceSubUnknown', const {});

  /// Toast: a picked file couldn't be copied for another reason (a cloud file
  /// that won't download, a provider that went away).
  static String get pickCopyFailedTitle => _fill('pickCopyFailedTitle', const {});

  /// Its line, naming the file.
  static String pickCopyFailedSub(String name) => _fill('pickCopyFailedSub', {'name': name});

  /// Its line when the file's name isn't known.
  static String get pickCopyFailedSubUnknown => _fill('pickCopyFailedSubUnknown', const {});

  /// The failed row of an import holo was closed in the middle of, after
  /// Transcribe or Retry (nothing is sent).
  static String get importCutOff => _fill('importCutOff', const {});

  /// The toast after a recording that couldn't be saved, and its line when
  /// the microphone gave no audio.
  static String get recordingNotSaved => _fill('recordingNotSaved', const {});
  static String get nothingRecorded => _fill('nothingRecorded', const {});

  /// The toast when Resume is tapped while a call or another app has the
  /// microphone: the recording stays paused.
  static String get microphoneBusy => _fill('microphoneBusy', const {});
  static String get microphoneBusySub => _fill('microphoneBusySub', const {});

  static String get reloadHolo => _fill('reloadHolo', const {});

  /// iPhone, Settings › Storage & backup › Recordings folder: the line under
  /// it, in place of the folder and its Change button.
  static String get recordingsFolderIphone => _fill('recordingsFolderIphone', const {});

  /// iPhone: the toast when Reload holo is tapped while a recording runs.
  static String get reloadBlockedTitle => _fill('reloadBlockedTitle', const {});

  static String get reloadBlockedSub => _fill('reloadBlockedSub', const {});

  /// Voice profiles, above the saved people: what ticking them does.
  static String get voiceProfilesPickHint => _fill('voiceProfilesPickHint', const {});

  /// Models & defaults, On this phone: the first words of a setting's help
  /// when it applies only to cloud models (Parallel chunks; Auto-summarize
  /// with a cloud summary model).
  static String get cloudModelsOnly => _fill('cloudModelsOnly', const {});

  /// A Bedrock model that needs the account opted in to AWS review (data
  /// retention mode aws_review; Claude Fable 5 and later) was refused
  /// because it isn't, in this region: the reason a failed summary shows,
  /// and the chat error card's title and text.
  static String get awsReviewNeeded => _fill('awsReviewNeeded', const {});

  static String get awsReviewNeededTitle => _fill('awsReviewNeededTitle', const {});

  static String get awsReviewNeededDetail => _fill('awsReviewNeededDetail', const {});

  /// A local text job failed because the runtime refused greedy decoding,
  /// the only way [model] was trained and tested (the native side never
  /// runs it with another sampler; a GPU refusal already moved it to the
  /// CPU, so retrying fails the same way).
  static String localModelGreedyRefused(String model) => _fill('localModelGreedyRefused', {'model': model});

  /// iPhone: a local text job didn't start because iOS left holo less free
  /// memory than app.json `phoneAi.iosMinFreeMemoryMB` (LocalLlm.swift's
  /// "low_memory").
  static String localModelLowMemory(String model) => _fill('localModelLowMemory', {'model': model});

  /// iPhone: the toast at start when the last run ended while [model] was
  /// working (LocalLlm.swift takeStoppedJob).
  static String get localJobStoppedTitle => _fill('localJobStoppedTitle', const {});
  static String localJobStoppedSub(String model) => _fill('localJobStoppedSub', {'model': model});

  /// [localJobStoppedSub] while Where AI runs is On this phone: a cloud
  /// model needs the switch to Both first.
  static String localJobStoppedSubPhoneOnly(String model) => _fill('localJobStoppedSubPhoneOnly', {'model': model});

  /// iPhone, Settings › Local inference › Tags, gists and summaries run on: the line under the
  /// greyed-out GPU choice.
  static String get gpuNotOnIphone => _fill('gpuNotOnIphone', const {});

  /// iPhone, Settings: the line under Local inference.
  static String get localInferenceRowIphone => _fill('localInferenceRowIphone', const {});

  /// Phone transcription needs both speaker packs. A
  /// model menu's line for the phone speech model while only they are
  /// missing.
  static String get phoneSpeakersFirst => _fill('phoneSpeakersFirst', const {});

  /// A phone transcription that started without some of its models;
  /// [models] are their names ("pyannote segmentation 3.0 and 3D-Speaker
  /// CAM++").
  static String phoneModelsMissing(List<String> models) => _fill('phoneModelsMissing', {'models': _joinNames(models)});

  /// Over a phone transcript whose speaker detection failed (Detect speakers
  /// on, both speaker models here), so it has one speaker.
  static String get phoneSpeakersMissed => _fill('phoneSpeakersMissed', const {});

  /// Over a cloud transcript when the request that names the picked people
  /// failed for all or some of its parts.
  static String get voiceNamesMissed => _fill('voiceNamesMissed', const {});

  /// Under a speech model on Settings › Local inference when its Download
  /// also fetches the speaker packs; [size] is the whole download ("210 MB").
  static String phoneDownloadAddsSpeakers(String size) => _fill('phoneDownloadAddsSpeakers', {'size': size});

  /// The greyed Detect speakers switch's help while a speaker pack is
  /// missing.
  static String get phoneSpeakersNeededHelp => _fill('phoneSpeakersNeededHelp', const {});

  /// Where AI runs' third choice (Settings, setup, toasts).
  static String get aiPlaceBoth => _fill('aiPlaceBoth', const {});

  /// Toast after a lock card's Switch to Both (with Undo).
  static String get aiModeNowBoth => _fill('aiModeNowBoth', const {});

  /// Settings › Where AI runs: the line under On this phone.
  static String get wherePhoneSub => _fill('wherePhoneSub', const {});

  /// Settings › Where AI runs: the line under Both.
  static String get whereBothSub => _fill('whereBothSub', const {});

  /// The summaries / chat / Ask lock while AI runs on this phone only and a
  /// key is saved: its title and text, and its button.
  static String get phoneOnlyLockTitle => _fill('phoneOnlyLockTitle', const {});
  static String get phoneOnlyLockBody => _fill('phoneOnlyLockBody', const {});

  /// The same card in a recording's chat and on Ask, and Settings' line in
  /// place of the Chat menu (user's wording, 2026-11-25).
  static String get phoneOnlyChatLockBody => _fill('phoneOnlyChatLockBody', const {});
  static String get phoneOnlyChatNote => _fill('phoneOnlyChatNote', const {});
  static String get switchToBoth => _fill('switchToBoth', const {});

  /// The question before a model pick Where AI runs doesn't allow.
  static String get switchToBothTitle => _fill('switchToBothTitle', const {});

  /// Its text for a phone [model] picked while AI runs in the cloud.
  static String switchToBothPhoneModel(String model) => _fill('switchToBothPhoneModel', {'model': model});

  /// Its text for a cloud speech-to-text [model] of [provider] picked while
  /// AI runs on this phone only: it sends the recording's audio.
  static String switchToBothCloudAudio(String model, String provider) =>
      _fill('switchToBothCloudAudio', {'model': model, 'provider': provider});

  /// Its text for a cloud tags or summaries [model] of [provider] picked
  /// while AI runs on this phone only: it sends the transcript.
  static String switchToBothCloudTranscript(String model, String provider) =>
      _fill('switchToBothCloudTranscript', {'model': model, 'provider': provider});

  /// The recording page's Transcribe button while this recording is being
  /// transcribed, and the background-work notification's button; after a
  /// tap, until the job has stopped.
  static String get stopTranscribing => _fill('stopTranscribing', const {});
  static String get stoppingTranscription => _fill('stoppingTranscription', const {});

  /// The toast after Stop transcribing, and its line for a first
  /// transcription (Transcribe again's is [transcribeAgainKept]).
  static String get transcriptionStopped => _fill('transcriptionStopped', const {});
  static String get recordingKept => _fill('recordingKept', const {});

  /// After that toast's line, when a cloud part was on its way at the Stop:
  /// it still answers and [provider] (its name, "OpenAI") bills it.
  static String partStillCharged(String provider) => _fill('partStillCharged', {'provider': provider});

  /// The same for [count] (2 or more) parts on their way, with a part never sent.
  static String partsStillCharged(int count, String provider) =>
      _fill('partsStillCharged', {'count': '$count', 'provider': provider});

  /// The same when every part of a recording sent in parts was answered or
  /// on its way: the whole recording is billed.
  static String allPartsStillCharged(String provider) => _fill('allPartsStillCharged', {'provider': provider});

  /// Long-press on Transcribe / Transcribe again: the model menu's title,
  /// its note, and the buttons' screen-reader hint.
  static String get transcribeWith => _fill('transcribeWith', const {});
  static String get transcribeWithNote => _fill('transcribeWithNote', const {});
  static String get transcribeWithHint => _fill('transcribeWithHint', const {});

  /// A summary written on the phone (it was "Rough notes"): the grey line
  /// under its heading ([model] is the phone model's name), the offer while
  /// no cloud summary can run ([minutes] is "3 minutes"), the model it
  /// needs, the card while it's written ([step] from [phoneSummaryWaiting],
  /// [phoneSummaryPart], [phoneSummaryOverviewStep]; [time] "1:42"), a
  /// failure and the notification.
  static String phoneSummaryLine(String model) => _fill('phoneSummaryLine', {'model': model});

  static String get phoneSummaryOfferTitle => _fill('phoneSummaryOfferTitle', const {});

  /// [key] from [providerKeyName] / [customModelKeyName] ("Gemini key").
  static String phoneSummaryOfferNoKey(String key, String minutes) =>
      _fill('phoneSummaryOfferNoKey', {'key': key, 'minutes': minutes});

  static String phoneSummaryOfferPhoneOnly(String minutes) => _fill('phoneSummaryOfferPhoneOnly', {'minutes': minutes});

  static String get phoneSummaryReplaces => _fill('phoneSummaryReplaces', const {});

  /// A job's cloud model without its key in Both: the key's name ("Gemini
  /// key", "key for Groq Llama"), the title naming it ("No Gemini key yet"),
  /// Suggest tags' line under it (with [tagsNoKeyPhone] when a local text
  /// model is ready: [phoneModel] "Qwen3.5 0.8B (fine-tuned)") and its
  /// button that runs the phone's model this once.
  static String providerKeyName(String provider) => _fill('providerKeyName', {'provider': provider});
  static String customModelKeyName(String model) => _fill('customModelKeyName', {'model': model});
  static String missingKeyTitle(String key) => _fill('missingKeyTitle', {'key': key});
  static String tagsNoKey(String model) => _fill('tagsNoKey', {'model': model});
  static String tagsNoKeyPhone(String model, String phoneModel) =>
      _fill('tagsNoKeyPhone', {'model': model, 'phoneModel': phoneModel});
  /// [tagsNoKeyPhone] for Re-tag all ("these recordings").
  static String tagsNoKeyPhoneAll(String model, String phoneModel) =>
      _fill('tagsNoKeyPhoneAll', {'model': model, 'phoneModel': phoneModel});
  static String get tagOnThisPhone => _fill('tagOnThisPhone', const {});

  static String phoneSummaryModelNeeded(String model) => _fill('phoneSummaryModelNeeded', {'model': model});

  static String phoneSummaryModelOnItsWay(String model, String status) =>
      _fill('phoneSummaryModelOnItsWay', {'model': model, 'status': status});

  static String phoneSummaryWriting(String step, String time) => _fill('phoneSummaryWriting', {'step': step, 'time': time});

  static String get phoneSummaryWaiting => _fill('phoneSummaryWaiting', const {});

  static String phoneSummaryPart(int part, int parts) => _fill('phoneSummaryPart', {'part': '$part', 'parts': '$parts'});

  static String get phoneSummaryOverviewStep => _fill('phoneSummaryOverviewStep', const {});

  static String get phoneSummaryFailed => _fill('phoneSummaryFailed', const {});

  static String get phoneSummaryNotice => _fill('phoneSummaryNotice', const {});

  static String phoneSummaryNoticeStep(String step) => _fill('phoneSummaryNoticeStep', {'step': step});

  /// Save to phone after a first save (Backup ready, Settings file ready,
  /// a voice profile file): the button that saves into the last folder
  /// again ([folder] is its name, "Download"), and the one that opens
  /// Android's folder picker instead.
  static String saveToFolderAgain(String folder) => _fill('saveToFolderAgain', {'folder': folder});

  static String get pickAnotherFolder => _fill('pickAnotherFolder', const {});

  /// Toast when the last folder refused the save; the reason goes under it
  /// and the folder picker opens.
  static String saveFolderFailed(String folder) => _fill('saveFolderFailed', {'folder': folder});
  static String savedInFolder(String folder) => _fill('savedInFolder', {'folder': folder});

  /// iPhone: why a save failed when iOS no longer lets holo into the folder
  /// picked earlier (moved, deleted, access lost).
  static String get saveFolderUnreachable => _fill('saveFolderUnreachable', const {});

  /// Error toast when the system share sheet fails to open; the reason
  /// goes under it.
  static String get shareFailed => _fill('shareFailed', const {});

  /// iPhone: the recording Live Activity (lock screen and Dynamic Island),
  /// Android's "Taking notes..." notification wording.
  static String get recordingActivityTitle => _fill('recordingActivityTitle', const {});
  static String get recordingActivityPause => _fill('recordingActivityPause', const {});
  static String get recordingActivityResume => _fill('recordingActivityResume', const {});
  static String get recordingActivityStop => _fill('recordingActivityStop', const {});

  /// A recording saved in pieces whose pieces couldn't be joined: the line
  /// under "Couldn’t save the recording" (at Stop) and under
  /// [recordingJoinFailedTitle] (at the next start).
  static String get recordingPiecesKept => _fill('recordingPiecesKept', const {});

  /// [recordingPiecesKept] when the join failed for lack of space: [size]
  /// "120 MB", how much to free.
  static String recordingPiecesNoSpace(String size) => _fill('recordingPiecesNoSpace', {'size': size});

  /// The toast at start after a recording cut off when holo was closed was
  /// put back together from its pieces: [length] "35:00", [title] in quotes.
  static String recordingRecoveredTitle(String length, String title) =>
      _fill('recordingRecoveredTitle', {'length': length, 'title': title});

  /// Its line: the piece being written was lost ([minutes]: app.json
  /// `recording.pieceMinutes`, the most that can be lost).
  static String recordingRecoveredLostEnd(int minutes) => _fill('recordingRecoveredLostEnd', {'minutes': '$minutes'});

  /// Its line when every piece was kept.
  static String get recordingRecoveredWhole => _fill('recordingRecoveredWhole', const {});

  /// The toast at start when the pieces couldn't be joined (kept for the next start).
  static String recordingJoinFailedTitle(String title) => _fill('recordingJoinFailedTitle', {'title': title});
  static String get recordingActivityDelete => _fill('recordingActivityDelete', const {});
  /// [time]: "01:23".
  static String recordingActivityPaused(String time) => _fill('recordingActivityPaused', {'time': time});

  /// Setup's last page: what a screen reader says for the folder note,
  /// which shows the menu icon where this names the Open library button.
  static String get setupDoneFoldersSpoken => _fill('setupDoneFoldersSpoken', const {});
  static String get setupDoneFoldersStyleSpoken => _fill('setupDoneFoldersStyleSpoken', const {});

  /// Models & defaults: the label (and menu title) of the language menu for
  /// new summaries, gists and new tags.
  static String get aiNotesLanguage => _fill('aiNotesLanguage', const {});

  /// The line under that menu.
  static String get aiNotesLanguageHelp => _fill('aiNotesLanguageHelp', const {});

  /// The line under that menu's "Same as the recording".
  static String get aiNotesLanguageSame => _fill('aiNotesLanguageSame', const {});

  /// The line under a language that menu greys out because the picked local
  /// model ([model]) can't write it.
  static String aiNotesLanguageLocalCant(String model) => _fill('aiNotesLanguageLocalCant', {'model': model});

  /// A second line under that menu: the saved [language] is one the picked
  /// local [model] can't write, so its jobs follow each recording.
  static String aiNotesLanguageLocalFallback(String model, String language) =>
      _fill('aiNotesLanguageLocalFallback', {'model': model, 'language': language});

  /// Under that menu while a phone tag model that doesn't write new tags in
  /// the picked language is picked.
  static String aiNotesLanguageLocalTags(String model) => _fill('aiNotesLanguageLocalTags', {'model': model});

  /// The toast after a pick in that menu.
  static String get aiNotesLanguageSaved => _fill('aiNotesLanguageSaved', const {});

  /// Models & defaults: the tags-and-gist model menu's label.
  static String get tagsAndGists => _fill('tagsAndGists', const {});

  /// Models & defaults › Auto-tag after transcription: the line under it
  /// (cloud Tags and gists model, or the phone's).
  static String get autoTagHelp => _fill('autoTagHelp', const {});
  static String get autoTagHelpPhone => _fill('autoTagHelpPhone', const {});

  /// Setup › after Decline, Where AI runs = Both: which of speech, tags and
  /// summaries run on phone models (a replay keeps the user's picks).
  static String get declinedPhoneSpeechTags => _fill('declinedPhoneSpeechTags', const {});
  static String get declinedPhoneSpeech => _fill('declinedPhoneSpeech', const {});
  static String get declinedPhoneSpeechTagsSummary => _fill('declinedPhoneSpeechTagsSummary', const {});
  static String get declinedPhoneSpeechSummary => _fill('declinedPhoneSpeechSummary', const {});

  /// Settings › About & privacy, data use off: only summaries run on the phone.
  static String get declinedPhoneSummary => _fill('declinedPhoneSummary', const {});

  /// The "Import settings?" confirmation's text.
  static String get importSettingsMessage => _fill('importSettingsMessage', const {});

  /// A long recording tagged by a local model ([part] of [parts] parts),
  /// then while its parts are combined: the recording page's tag chip and
  /// the background-work notification ([title] is quoted).
  static String taggingPart(int part, int parts) => _fill('taggingPart', {'part': '$part', 'parts': '$parts'});
  static String taggingPartNotice(String title, int part, int parts) =>
      _fill('taggingPartNotice', {'title': title, 'part': '$part', 'parts': '$parts'});
  static String get taggingMerging => _fill('taggingMerging', const {});
  static String taggingMergingNotice(String title) => _fill('taggingMergingNotice', {'title': title});

  /// Its Stop (the recording page's chip, the notification's button);
  /// [stoppingTagging]: Re-tag all's button after a tap.
  static String get stopTagging => _fill('stopTagging', const {});
  static String get stoppingTagging => _fill('stoppingTagging', const {});
  static String get stopSummarizing => _fill('stopSummarizing', const {});

  /// What the answer's place says until its first word: [thinking] to a
  /// screen reader, [thinkingFor] on the screen.
  static String get thinking => _fill('thinking', const {});
  static String thinkingFor(Duration elapsed) {
    final seconds = '${elapsed.inSeconds % Duration.secondsPerMinute}';
    return elapsed.inMinutes == 0
        ? _fill('thinkingSeconds', {'seconds': seconds})
        : _fill('thinkingMinutes', {'minutes': '${elapsed.inMinutes}', 'seconds': seconds});
  }

  /// holo's notification while a cloud model works, on Android: a chat or
  /// Ask answer (with its Stop), one recording's tags, and a request of no
  /// named job.
  static String get answeringNotice => _fill('answeringNotice', const {});
  static String get stopAnswering => _fill('stopAnswering', const {});
  static String get suggestingTagsNotice => _fill('suggestingTagsNotice', const {});
  static String get cloudRequestNotice => _fill('cloudRequestNotice', const {});

  /// The recording page while a phone transcription waits for a stopped one.
  static String get finishingStoppedTranscription => _fill('finishingStoppedTranscription', const {});

  /// Suggest tags, Retag and Re-tag all: the tag model refused the request.
  static String get tagsDeclined => _fill('tagsDeclined', const {});

  static String get taggingStopped => _fill('taggingStopped', const {});
  static String get taggingStoppedKept => _fill('taggingStoppedKept', const {});

  /// The note under a recording's tags after holo was closed (by Android or
  /// iOS for memory, a crash or a swipe-away: holo can't tell which) while a
  /// tag run on the phone was working; the old tags stay. With a hint:
  /// [tagsInterruptedHintGpu] while the GPU can run tags and they run on the
  /// CPU, else [tagsInterruptedHintCloud]. [tagsInterruptedRetag] runs it
  /// again, [tagsInterruptedDismiss] hides the note.
  static String get tagsInterrupted => _fill('tagsInterrupted', const {});
  static String get tagsInterruptedHintGpu => _fill('tagsInterruptedHintGpu', const {});
  static String get tagsInterruptedHintCloud => _fill('tagsInterruptedHintCloud', const {});

  /// The two hints while Where AI runs is On this phone: no cloud model
  /// without the switch to Both, so the hint says that.
  static String get tagsInterruptedHintGpuPhoneOnly => _fill('tagsInterruptedHintGpuPhoneOnly', const {});
  static String get tagsInterruptedHintCloudPhoneOnly => _fill('tagsInterruptedHintCloudPhoneOnly', const {});
  /// A local text model's own GPU run failed (it ran on the CPU, and does
  /// from now on; the other local model keeps the GPU): the toast's title
  /// and line, and Settings › Local inference's line while GPU is picked.
  static String gpuModelFellBackTitle(String model) => _fill('gpuModelFellBackTitle', {'model': model});
  static String get gpuModelFellBackSub => _fill('gpuModelFellBackSub', const {});
  static String gpuModelFellBackLine(String model) => _fill('gpuModelFellBackLine', {'model': model});

  /// Settings › Local inference, a model row whose file is older than the
  /// one holo pins now: the line's end, the line after a failed update, its
  /// button and the button's screen-reader label.
  static String get localModelUpdateAvailable => _fill('localModelUpdateAvailable', const {});
  static String localModelUpdateFailed(String error) => _fill('localModelUpdateFailed', {'error': error});
  static String get localModelUpdate => _fill('localModelUpdate', const {});
  static String localModelUpdateSemantic(String model, String size) =>
      _fill('localModelUpdateSemantic', {'model': model, 'size': size});
  static String get tagsInterruptedRetag => _fill('tagsInterruptedRetag', const {});
  static String get tagsInterruptedDismiss => _fill('tagsInterruptedDismiss', const {});

  /// A transcription or summary (cloud or phone) the app was closed in: the
  /// failure line at the next start, with Retry.
  static String get jobStoppedAppClosed => _fill('jobStoppedAppClosed', const {});

  /// Settings › Tags › Re-tag all while it runs ([done] of [total]
  /// recordings; a long one's [part] of [parts]), on the page and in the
  /// notification; its Stop; the toast and panel after a Stop.
  static String retagProgress(int done, int total) => _fill('retagProgress', {'done': '$done', 'total': '$total'});
  /// [recording]: the one being tagged now, from 1 (not the finished ones).
  static String retagPartProgress(int recording, int total, int part, int parts) =>
      _fill('retagPartProgress', {'recording': '$recording', 'total': '$total', 'part': '$part', 'parts': '$parts'});
  static String retagMergeProgress(int recording, int total) =>
      _fill('retagMergeProgress', {'recording': '$recording', 'total': '$total'});
  static String get stopRetag => _fill('stopRetag', const {});
  static String retagStopped(int done, int total) => _fill('retagStopped', {'done': '$done', 'total': '$total'});

  /// Ask across recordings › Preparing older recordings: its Stop button and
  /// that button after a tap; the card's line (and the notification) after
  /// Stop until a cloud run ends; the toast after.
  static String get stopPreparing => _fill('stopPreparing', const {});
  static String get stoppingPreparing => _fill('stoppingPreparing', const {});
  static String get preparingStoppingCloud => _fill('preparingStoppingCloud', const {});
  /// Prepare older recordings' confirm on a phone model, with the time
  /// estimate when [duration] is given.
  static String prepareConfirmPhone(String model, {String? duration}) => duration == null
      ? _fill('prepareConfirmPhone', {'model': model})
      : _fill('prepareConfirmPhoneTime', {'model': model, 'duration': duration});
  static String preparingStopped(int done, int total) =>
      _fill('preparingStopped', {'done': '$done', 'total': '$total'});

  /// Re-tag all's confirm on a local model: [duration] is "about 12 minutes".
  static String retagLocalEstimate(String duration) => _fill('retagLocalEstimate', {'duration': duration});
}

Map<String, String> _texts = const {};

/// "A", "A and B", "A, B and C".
String _joinNames(List<String> names) =>
    names.length < 2 ? names.join() : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';

String _fill(String key, Map<String, String> values) {
  var text = _texts[key] ?? appTextMessages[key]!.fallback;
  values.forEach((name, value) => text = text.replaceAll('{$name}', value));
  return text;
}

/// Reads [text] (the file) into [AppText]. A message that is missing, empty
/// or lacks a placeholder the code fills keeps its fallback, and a key the
/// code doesn't read is reported; a file that can't be read at all leaves
/// the messages as they were, so a broken edit can't stop holo starting.
void readAppText(String text) {
  try {
    _texts = parseAppText(text, problem: (p) => debugPrint('Text: $p'));
  } catch (e) {
    debugPrint('Text: $appTextAsset could not be read: $e');
  }
}

/// The file's usable messages by key; [problem] gets each fault.
Map<String, String> parseAppText(String text, {void Function(String problem)? problem}) {
  final report = problem ?? (_) {};
  final json = jsonDecode(text);
  if (json is! Map<String, dynamic>) throw const FormatException('app_en.arb must be a JSON object');
  final out = <String, String>{};
  for (final key in json.keys) {
    if (key.startsWith('@')) continue;
    final message = appTextMessages[key];
    if (message == null) {
      report('unknown message "$key"');
      continue;
    }
    final value = json[key];
    if (value is! String || value.trim().isEmpty) {
      report('"$key" must be some text');
      continue;
    }
    final missing = message.placeholders.where((name) => !value.contains('{$name}'));
    if (missing.isNotEmpty) {
      report('"$key" must contain ${missing.map((n) => '{$n}').join(', ')}');
      continue;
    }
    out[key] = value;
  }
  for (final key in appTextMessages.keys) {
    if (!json.containsKey(key)) report('"$key" is missing');
  }
  return out;
}
