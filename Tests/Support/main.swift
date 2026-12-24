import Foundation

// Runs every test and exits with 1 if any check failed.
// Usage: swift run PentaxAITests   (no camera, network or AI server needed)

print("PentaxAI tests")
await runTest("AIClientTests.testModelListSendsTheKey") { try await AIClientTests().testModelListSendsTheKey() }
await runTest("AIClientTests.testNoKeyMeansNoAuthorizationHeader") { try await AIClientTests().testNoKeyMeansNoAuthorizationHeader() }
await runTest("AIClientTests.testBackupAnswersWhenTheServerAddressDoesNot") { try await AIClientTests().testBackupAnswersWhenTheServerAddressDoesNot() }
await runTest("AIClientTests.testNoServerAnswering") { await AIClientTests().testNoServerAnswering() }
await runTest("AIClientTests.testChatRequestAndThinkingIsDropped") { try await AIClientTests().testChatRequestAndThinkingIsDropped() }
await runTest("AIClientTests.testContentAsPartsAndReasoningFieldIgnored") { try AIClientTests().testContentAsPartsAndReasoningFieldIgnored() }
await runTest("AIClientTests.testServerErrorMessageIsKept") { await AIClientTests().testServerErrorMessageIsKept() }
await runTest("AIClientTests.testEmbeddings") { try await AIClientTests().testEmbeddings() }
await runTest("EndpointPolicyTests.testLocalAddressesAreAllowed") { EndpointPolicyTests().testLocalAddressesAreAllowed() }
await runTest("EndpointPolicyTests.testV1IsAddedAndTheSlashDropped") { EndpointPolicyTests().testV1IsAddedAndTheSlashDropped() }
await runTest("EndpointPolicyTests.testPublicAddressNeedsTheSwitch") { EndpointPolicyTests().testPublicAddressNeedsTheSwitch() }
await runTest("EndpointPolicyTests.testBadAddresses") { EndpointPolicyTests().testBadAddresses() }
await runTest("ProfileTests.testExportLeavesTheKeyOutUnlessAsked") { try ProfileTests().testExportLeavesTheKeyOutUnlessAsked() }
await runTest("ProfileTests.testOtherFilesAreRefused") { ProfileTests().testOtherFilesAreRefused() }
await runTest("ProfileTests.testMissingFieldsGetDefaults") { try ProfileTests().testMissingFieldsGetDefaults() }
await runTest("VerdictTests.testFewBrightPixelsPass") { VerdictTests().testFewBrightPixelsPass() }
await runTest("VerdictTests.testNewBrightPixelsAreWatchedThenActedOn") { VerdictTests().testNewBrightPixelsAreWatchedThenActedOn() }
await runTest("VerdictTests.testUnfairComparisonDoesNotCountNewPixels") { VerdictTests().testUnfairComparisonDoesNotCountNewPixels() }
await runTest("VerdictTests.testTotalThresholdsAreEditable") { VerdictTests().testTotalThresholdsAreEditable() }
await runTest("VerdictTests.testPromptHoldsNoBodyIDOrFileName") { VerdictTests().testPromptHoldsNoBodyIDOrFileName() }
await runTest("VerdictTests.testPromptNamesWhichPixelsShowInPhotos") { VerdictTests().testPromptNamesWhichPixelsShowInPhotos() }
await runTest("VerdictTests.testShortFrameIsTooShortToJudge") { VerdictTests().testShortFrameIsTooShortToJudge() }
await runTest("VerdictTests.testDifferentCountingLevelsAreNotAFairComparison") { VerdictTests().testDifferentCountingLevelsAreNotAFairComparison() }
await runTest("VerdictTests.testExposureTimesAreRead") { VerdictTests().testExposureTimesAreRead() }
await runTest("VerdictTests.testOlderSavedThresholdsStillLoad") { try VerdictTests().testOlderSavedThresholdsStillLoad() }
await runTest("NumberCheckTests.testGivenNumbersPass") { NumberCheckTests().testGivenNumbersPass() }
await runTest("NumberCheckTests.testNewNumbersAreCaught") { NumberCheckTests().testNewNumbersAreCaught() }
await runTest("NumberCheckTests.testNumbersAreFoundAsWritten") { NumberCheckTests().testNumbersAreFoundAsWritten() }
await runTest("ReportWriterTests.testAGoodReplyIsUsed") { await ReportWriterTests().testAGoodReplyIsUsed() }
await runTest("ReportWriterTests.testMadeUpNumberGetsOneMoreTry") { await ReportWriterTests().testMadeUpNumberGetsOneMoreTry() }
await runTest("ReportWriterTests.testTwoBadRepliesMeanNoSummary") { await ReportWriterTests().testTwoBadRepliesMeanNoSummary() }
await runTest("ReportWriterTests.testServerWithoutSchemaSupportIsAskedInWords") { await ReportWriterTests().testServerWithoutSchemaSupportIsAskedInWords() }
await runTest("ReportWriterTests.testServerDownMeansNoSummary") { await ReportWriterTests().testServerDownMeansNoSummary() }
await runTest("ReportWriterTests.testNoModelChosen") { await ReportWriterTests().testNoModelChosen() }
await runTest("FineTuneReportTests.testClearBestIsActedOn") { FineTuneReportTests().testClearBestIsActedOn() }
await runTest("FineTuneReportTests.testBestAtTheEndOrNoisyRepeatsAreWatched") { FineTuneReportTests().testBestAtTheEndOrNoisyRepeatsAreWatched() }
await runTest("FineTuneReportTests.testComparesOnlyWithTheSameBodyAndLens") { FineTuneReportTests().testComparesOnlyWithTheSameBodyAndLens() }
await runTest("FineTuneReportTests.testPromptHoldsNoBodyIDOrRawScores") { FineTuneReportTests().testPromptHoldsNoBodyIDOrRawScores() }
await runTest("FineTuneReportTests.testChartsAndMoreHistoryInDepth") { FineTuneReportTests().testChartsAndMoreHistoryInDepth() }
await runTest("LensReportTests.testSameSideTrailingAtTwoAperturesIsActedOn") { LensReportTests().testSameSideTrailingAtTwoAperturesIsActedOn() }
await runTest("LensReportTests.testOneApertureOrSmallGapsAreNotActedOn") { LensReportTests().testOneApertureOrSmallGapsAreNotActedOn() }
await runTest("LensReportTests.testTooDarkIsInconclusive") { LensReportTests().testTooDarkIsInconclusive() }
await runTest("LensReportTests.testComparesOnlyAtTheSameApertureHeightAndPixelShift") { LensReportTests().testComparesOnlyAtTheSameApertureHeightAndPixelShift() }
await runTest("StarFocusReportTests.testCleanCurvePasses") { StarFocusReportTests().testCleanCurvePasses() }
await runTest("StarFocusReportTests.testEdgeBrokenCurveAndFewStarsAreWatched") { StarFocusReportTests().testEdgeBrokenCurveAndFewStarsAreWatched() }
await runTest("StarFocusReportTests.testSweepsAreNeverComparedInThePrompt") { StarFocusReportTests().testSweepsAreNeverComparedInThePrompt() }
await runTest("HealthReportTests.testShutterCountSinceLastMonth") { HealthReportTests().testShutterCountSinceLastMonth() }
await runTest("HealthReportTests.testPromptHoldsNoNotesOrBodyID") { HealthReportTests().testPromptHoldsNoNotesOrBodyID() }
await runTest("HealthReportTests.testShutterCountGoingDownOrMoreDustIsWatched") { HealthReportTests().testShutterCountGoingDownOrMoreDustIsWatched() }
await runTest("ReportPromptTests.testHotPixelQuickPromptIsUnchangedAndDepthAddsMore") { ReportPromptTests().testHotPixelQuickPromptIsUnchangedAndDepthAddsMore() }
await runTest("ReportPromptTests.testExplainInDepthAsksForMoreRoom") { await ReportPromptTests().testExplainInDepthAsksForMoreRoom() }
await runTest("ReportPromptTests.testOlderSavedReportThresholdsStillLoad") { try ReportPromptTests().testOlderSavedReportThresholdsStillLoad() }
await runTest("ReportPromptTests.testEachReportCitesOnlyNumbersItWasGiven") { try await ReportPromptTests().testEachReportCitesOnlyNumbersItWasGiven() }

await runTest("ManualCatalogTests.testBuiltInListNamesAndFinds") { try ManualCatalogTests().testBuiltInListNamesAndFinds() }
await runTest("ManualCatalogTests.testOnlyRicohOverHTTPSIsDownloaded") { ManualCatalogTests().testOnlyRicohOverHTTPSIsDownloaded() }
await runTest("ManualReadingTests.testBodyComesFromTheFileOrItsFirstPages") { ManualReadingTests().testBodyComesFromTheFileOrItsFirstPages() }
await runTest("ManualReadingTests.testPrintedPageNumbersAndHeadings") { ManualReadingTests().testPrintedPageNumbersAndHeadings() }
await runTest("ManualReadingTests.testChunksStayOnTheirPageAndKeepTheHeading") { ManualReadingTests().testChunksStayOnTheirPageAndKeepTheHeading() }
await runTest("ManualReadingTests.testButtonIconsAreMarked") { ManualReadingTests().testButtonIconsAreMarked() }
await runTest("ManualReadingTests.testLoneLettersOutsideBodyFontAreIcons") { ManualReadingTests().testLoneLettersOutsideBodyFontAreIcons() }
await runTest("ManualReadingTests.testKeywordQueryKeepsMenuNamesWhole") { ManualReadingTests().testKeywordQueryKeepsMenuNamesWhole() }
await runTest("ManualReadingTests.testShortNamesAreSpelledOut") { ManualReadingTests().testShortNamesAreSpelledOut() }
await runTest("ManualSearchTests.testKeywordSearchIsExactAndLimitedToTheBody") { try await ManualSearchTests().testKeywordSearchIsExactAndLimitedToTheBody() }
await runTest("ManualSearchTests.testShortNamesFindThePageThatSpellsThemOut") { try await ManualSearchTests().testShortNamesFindThePageThatSpellsThemOut() }
await runTest("ManualSearchTests.testMeaningSearchFindsWhatKeywordsMiss") { try await ManualSearchTests().testMeaningSearchFindsWhatKeywordsMiss() }
await runTest("ManualSearchTests.testEmbeddingProblemsLeaveKeywordSearch") { try await ManualSearchTests().testEmbeddingProblemsLeaveKeywordSearch() }
await runTest("ManualSearchTests.testFusionRewardsBothLists") { ManualSearchTests().testFusionRewardsBothLists() }
await runTest("ManualSearchTests.testIndexPlanFollowsTheFolder") { ManualSearchTests().testIndexPlanFollowsTheFolder() }
await runTest("ManualSearchTests.testOnlyTheCurrentModelsVectorsAreUsed") { try await ManualSearchTests().testOnlyTheCurrentModelsVectorsAreUsed() }
await runTest("ManualAnswerTests.testACitedAnswerIsUsed") { await ManualAnswerTests().testACitedAnswerIsUsed() }
await runTest("ManualAnswerTests.testAMadeUpSourceGetsOneMoreTry") { await ManualAnswerTests().testAMadeUpSourceGetsOneMoreTry() }
await runTest("ManualAnswerTests.testNotInTheManual") { await ManualAnswerTests().testNotInTheManual() }
await runTest("ManualAnswerTests.testPicturesThenSchemaAreDroppedWhenTheServerRefuses") { await ManualAnswerTests().testPicturesThenSchemaAreDroppedWhenTheServerRefuses() }
await runTest("ManualAnswerTests.testEachCitedPageShowsOnce") { ManualAnswerTests().testEachCitedPageShowsOnce() }
await runTest("ManualAnswerTests.testAnswerChecks") { ManualAnswerTests().testAnswerChecks() }
await runTest("ManualAnswerTests.testStepsLoseTheirOwnNumbers") { ManualAnswerTests().testStepsLoseTheirOwnNumbers() }
await runTest("ManualTestQuestionTests.testTheTestFileAndItsVerdicts") { try ManualTestQuestionTests().testTheTestFileAndItsVerdicts() }
await runTest("ManualDownloadTests.testAPDFIsSavedUnderTheBodyName") { try await ManualDownloadTests().testAPDFIsSavedUnderTheBodyName() }
await runTest("ManualDownloadTests.testBadDownloadsAreRefused") { await ManualDownloadTests().testBadDownloadsAreRefused() }
await runTest("WordPieceTests.testTokensMatchHuggingFace") { try WordPieceTests().testTokensMatchHuggingFace() }
await runTest("WordPieceTests.testAVocabularyWithoutItsMarkersIsRefused") { WordPieceTests().testAVocabularyWithoutItsMarkersIsRefused() }
await runTest("SafeTensorsTests.testHalfAndBrainFloatNumbersAreRead") { try SafeTensorsTests().testHalfAndBrainFloatNumbersAreRead() }
await runTest("SafeTensorsTests.testBrokenFilesAreRefused") { SafeTensorsTests().testBrokenFilesAreRefused() }
await runTest("BertEncoderTests.testTheTinyModelMatchesTheReference") { try BertEncoderTests().testTheTinyModelMatchesTheReference() }
await runTest("BertEncoderTests.testTokensTheModelCantTakeAreRefused") { try BertEncoderTests().testTokensTheModelCantTakeAreRefused() }
await runTest("LocalEmbeddingModelTests.testTheModelOnThisMacGivesTheReferenceVectors") { try await LocalEmbeddingModelTests().testTheModelOnThisMacGivesTheReferenceVectors() }
await runTest("LocalEmbeddingModelTests.testAMissingOrBrokenModelSaysHowToFixIt") { try await LocalEmbeddingModelTests().testAMissingOrBrokenModelSaysHowToFixIt() }
await runTest("SearchModelDownloadTests.testTheModelIsDownloadedCheckedAndDeleted") { try await SearchModelDownloadTests().testTheModelIsDownloadedCheckedAndDeleted() }
await runTest("SearchModelDownloadTests.testABadDownloadLeavesNothing") { await SearchModelDownloadTests().testABadDownloadLeavesNothing() }
await runTest("SearchModelDownloadTests.testOnlyHuggingFaceOverHTTPSIsAllowed") { SearchModelDownloadTests().testOnlyHuggingFaceOverHTTPSIsAllowed() }
await runTest("SearchModelDownloadTests.testThePinnedModelIsBgeSmall") { SearchModelDownloadTests().testThePinnedModelIsBgeSmall() }
await runTest("RealSearchModelTests.testTheDownloadedModelFindsTheRightPassage") { try await RealSearchModelTests().testTheDownloadedModelFindsTheRightPassage() }
await runTest("CameraSettingsTests.testSettingsGetNamesFromTheStandardAndTheStatusBlock") { CameraSettingsTests().testSettingsGetNamesFromTheStandardAndTheStatusBlock() }
await runTest("CameraSettingsTests.testTheK1StatusBlockGivesMoreSettings") { CameraSettingsTests().testTheK1StatusBlockGivesMoreSettings() }
await runTest("CameraSettingsTests.testStatusBlockChangesShowWhereASettingLives") { CameraSettingsTests().testStatusBlockChangesShowWhereASettingLives() }
await runTest("CameraSettingsTests.testQuestionsPickTheirSettings") { CameraSettingsTests().testQuestionsPickTheirSettings() }
await runTest("CameraSettingsTests.testPromptCarriesOnlyKnownSettingsForTheSameCamera") { CameraSettingsTests().testPromptCarriesOnlyKnownSettingsForTheSameCamera() }
await runTest("CameraSettingsTests.testCameraNoteIsCheckedAgainstTheCamera") { CameraSettingsTests().testCameraNoteIsCheckedAgainstTheCamera() }
await runTest("CameraSettingsTests.testAnswerKeepsAGoodNoteAndDropsABadOne") { await CameraSettingsTests().testAnswerKeepsAGoodNoteAndDropsABadOne() }
await runTest("SettingsCheckTests.testTheShootingRowsMatchTheOtherTabs") { SettingsCheckTests().testTheShootingRowsMatchTheOtherTabs() }
await runTest("SettingsCheckTests.testThePlanAndWhatTheModelIsGiven") { SettingsCheckTests().testThePlanAndWhatTheModelIsGiven() }
await runTest("SettingsCheckTests.testEachFindingIsCheckedAgainstTheCamera") { try SettingsCheckTests().testEachFindingIsCheckedAgainstTheCamera() }
await runTest("SettingsCheckTests.testAReviewGetsOneMoreTryThenKeepsWhatPasses") { await SettingsCheckTests().testAReviewGetsOneMoreTryThenKeepsWhatPasses() }
await runTest("SettingsCheckTests.testEverythingFitsAndWhenThereIsNoReview") { await SettingsCheckTests().testEverythingFitsAndWhenThereIsNoReview() }
await runTest("SettingsCheckTests.testEachChangeSearchesTheManualForItsSetting") { SettingsCheckTests().testEachChangeSearchesTheManualForItsSetting() }
await runTest("SettingsCheckTests.testTheOverviewComesFirstWithEachKeySetting") { await SettingsCheckTests().testTheOverviewComesFirstWithEachKeySetting() }
await runTest("LensCatalogTests.testEveryListedLensParses") { LensCatalogTests().testEveryListedLensParses() }
await runTest("LensCatalogTests.testNamedLensesGiveTheirDetails") { LensCatalogTests().testNamedLensesGiveTheirDetails() }
await runTest("LensCatalogTests.testSharedAndGenericCodes") { LensCatalogTests().testSharedAndGenericCodes() }
await runTest("LensCatalogTests.testPhotoNamesMatchListRows") { LensCatalogTests().testPhotoNamesMatchListRows() }
await runTest("LensBagTests.testTogglesEditsAndARoundTrip") { try LensBagTests().testTogglesEditsAndARoundTrip() }
await runTest("LensBagTests.testADamagedFileStartsEmptyAndIsKept") { try LensBagTests().testADamagedFileStartsEmptyAndIsKept() }
await runTest("LensBagTests.testEditsSurviveAListUpdateAndOldFilesRead") { try LensBagTests().testEditsSurviveAListUpdateAndOldFilesRead() }
await runTest("MountedLensTests.testTheK1StatusBlockGivesTheLensCode") { try MountedLensTests().testTheK1StatusBlockGivesTheLensCode() }
await runTest("MountedLensTests.testListedLensesInAndOutOfTheBag") { MountedLensTests().testListedLensesInAndOutOfTheBag() }
await runTest("MountedLensTests.testManualLensesAreFoundByKind") { MountedLensTests().testManualLensesAreFoundByKind() }
await runTest("MountedLensTests.testThePhotosLensNameIsMatchedToTheBag") { MountedLensTests().testThePhotosLensNameIsMatchedToTheBag() }
await runTest("MountedLensTests.testTheLensPlaceIsLearnedFromTwoPhotosWithDifferentLenses") { try MountedLensTests().testTheLensPlaceIsLearnedFromTwoPhotosWithDifferentLenses() }
await runTest("MountedLensTests.testTheLensFinderFindsWhereAnotherBodyKeepsTheCode") { try MountedLensTests().testTheLensFinderFindsWhereAnotherBodyKeepsTheCode() }

await runTest("LiveReadingsTests.testClippingAndBrightnessAreCounted") { LiveReadingsTests().testClippingAndBrightnessAreCounted() }
await runTest("LiveReadingsTests.testOneClippedChannelCounts") { LiveReadingsTests().testOneClippedChannelCounts() }
await runTest("LiveReadingsTests.testFocusPeakingFindsWhereTheSharpDetailIs") { LiveReadingsTests().testFocusPeakingFindsWhereTheSharpDetailIs() }
await runTest("LiveReadingsTests.testMotionComparesWithTheFrameBefore") { LiveReadingsTests().testMotionComparesWithTheFrameBefore() }
await runTest("LiveReadingsTests.testATinyFrameGivesEmptyReadings") { LiveReadingsTests().testATinyFrameGivesEmptyReadings() }
await runTest("CoachWarningTests.testWarningsFollowTheShootingMode") { CoachWarningTests().testWarningsFollowTheShootingMode() }
await runTest("CoachWarningTests.testTextIsWrittenTheSameWayOnScreenAndInThePrompt") { CoachWarningTests().testTextIsWrittenTheSameWayOnScreenAndInThePrompt() }
await runTest("CoachWarningTests.testFocusMovesAreSaidInPlainWords") { CoachWarningTests().testFocusMovesAreSaidInPlainWords() }
await runTest("CoachChangeTests.testChangesAreFoundOnTheCamerasOwnList") { try CoachChangeTests().testChangesAreFoundOnTheCamerasOwnList() }
await runTest("CoachChangeTests.testAChangeTheCameraDoesNotListIsRefused") { CoachChangeTests().testAChangeTheCameraDoesNotListIsRefused() }
await runTest("CoachChangeTests.testApplyChecksTheCameraAsItIsNow") { try CoachChangeTests().testApplyChecksTheCameraAsItIsNow() }
await runTest("CoachTipTests.testThePromptCarriesReadingsAndRangesButNoCodes") { CoachTipTests().testThePromptCarriesReadingsAndRangesButNoCodes() }
await runTest("CoachTipTests.testThePromptLeadsWithTheProblemsTheAppFound") { CoachTipTests().testThePromptLeadsWithTheProblemsTheAppFound() }
await runTest("CoachTipTests.testRepliesAreReadWithWordsAroundThem") { try CoachTipTests().testRepliesAreReadWithWordsAroundThem() }
await runTest("CoachTipTests.testAGoodTipComesWithItsChange") { await CoachTipTests().testAGoodTipComesWithItsChange() }
await runTest("CoachTipTests.testANumberFromNowhereGetsOneMoreTry") { await CoachTipTests().testANumberFromNowhereGetsOneMoreTry() }
await runTest("CoachTipTests.testTwoBadRepliesMeanNoTip") { await CoachTipTests().testTwoBadRepliesMeanNoTip() }
await runTest("CoachTipTests.testAChangeOffTheListIsLeftOffAndTheTipKept") { await CoachTipTests().testAChangeOffTheListIsLeftOffAndTheTipKept() }
await runTest("CoachTipTests.testServerRefusalsDropThePictureThenTheSchema") { await CoachTipTests().testServerRefusalsDropThePictureThenTheSchema() }
await runTest("CoachTipTests.testNoQuickModelOrNoServerMeansNoTip") { await CoachTipTests().testNoQuickModelOrNoServerMeansNoTip() }
await runTest("CoachTipTests.testNumbersCanBeRoundedButNotMadeUp") { CoachTipTests().testNumbersCanBeRoundedButNotMadeUp() }
await runTest("CoachSchedulerTests.testAutoTipsWaitForASteadyViewAndAChange") { CoachSchedulerTests().testAutoTipsWaitForASteadyViewAndAChange() }
await runTest("CoachSchedulerTests.testWhatCountsAsAChange") { CoachSchedulerTests().testWhatCountsAsAChange() }
await runTest("CoachSchedulerTests.testSessionsAreSavedWithTheirRatings") { try CoachSchedulerTests().testSessionsAreSavedWithTheirRatings() }
await runTest("PhotoExifTests.testSettingsAreReadFromImageIOsKeys") { PhotoExifTests().testSettingsAreReadFromImageIOsKeys() }
await runTest("PhotoExifTests.testValuesAreWrittenTheWayPhotographersSayThem") { PhotoExifTests().testValuesAreWrittenTheWayPhotographersSayThem() }
await runTest("RawFileContentsTests.testPreviewsAndPixelShiftFramesAreFoundInBothByteOrders") { RawFileContentsTests().testPreviewsAndPixelShiftFramesAreFoundInBothByteOrders() }
await runTest("CoachGuideTests.testTheGuideIsSplitBetweenLiveViewAndPhotoReview") { CoachGuideTests().testTheGuideIsSplitBetweenLiveViewAndPhotoReview() }
await runTest("CoachGuideTests.testYourCopyWinsOverTheBuiltInOne") { try CoachGuideTests().testYourCopyWinsOverTheBuiltInOne() }
await runTest("CoachGuideTests.testTheGuideVersionIsInTheLabelSavedWithEachTip") { CoachGuideTests().testTheGuideVersionIsInTheLabelSavedWithEachTip() }
await runTest("CoachGuideTests.testATooLargeGuideIsNotSent") { try CoachGuideTests().testATooLargeGuideIsNotSent() }
await runTest("CoachGuideTests.testEveryKindShipsAGuideThatFitsBothUses") { try CoachGuideTests().testEveryKindShipsAGuideThatFitsBothUses() }
await runTest("CoachGuideTests.testStudioLightIsReadFromTheCameraAndTheFile") { CoachGuideTests().testStudioLightIsReadFromTheCameraAndTheFile() }
await runTest("CoachGuideTests.testStudioLiveViewUnderFlashSticksToPoseAndLight") { CoachGuideTests().testStudioLiveViewUnderFlashSticksToPoseAndLight() }
await runTest("CoachGuideTests.testStudioUnderContinuousLightKeepsEveryTip") { CoachGuideTests().testStudioUnderContinuousLightKeepsEveryTip() }
await runTest("CoachGuideTests.testStudioPhotoReviewCoachesTheLight") { await CoachGuideTests().testStudioPhotoReviewCoachesTheLight() }
await runTest("RawFileContentsTests.testBrokenFilesGiveNothingAndNeverLoop") { RawFileContentsTests().testBrokenFilesGiveNothingAndNeverLoop() }
await runTest("RawFileContentsTests.testOnlyPicturesCountAsPreviews") { RawFileContentsTests().testOnlyPicturesCountAsPreviews() }
await runTest("RawFileContentsTests.testTheFolderListsPhotosNewestFirst") { try RawFileContentsTests().testTheFolderListsPhotosNewestFirst() }
await runTest("PhotoAdviceTests.testAdviceIsCheckedAgainstThePhotosOwnSettings") { try PhotoAdviceTests().testAdviceIsCheckedAgainstThePhotosOwnSettings() }
await runTest("PhotoAdviceTests.testThePromptCarriesSettingsReadingsAndRangesButNoFileName") { PhotoAdviceTests().testThePromptCarriesSettingsReadingsAndRangesButNoFileName() }
await runTest("PhotoReviewerTests.testWithoutACameraTipsAreAdvice") { await PhotoReviewerTests().testWithoutACameraTipsAreAdvice() }
await runTest("PhotoReviewerTests.testWithTheCameraConnectedApplyIsOfferedWhereItCanBe") { await PhotoReviewerTests().testWithTheCameraConnectedApplyIsOfferedWhereItCanBe() }
await runTest("PhotoReviewerTests.testANumberFromNowhereGetsOneMoreTry") { await PhotoReviewerTests().testANumberFromNowhereGetsOneMoreTry() }
await runTest("PhotoReviewerTests.testOnTheLastTryWhatPassesIsKept") { await PhotoReviewerTests().testOnTheLastTryWhatPassesIsKept() }
await runTest("PhotoReviewerTests.testRefusalsDropThePictureAndBadRepliesMeanNoReview") { await PhotoReviewerTests().testRefusalsDropThePictureAndBadRepliesMeanNoReview() }
await runTest("PhotoReviewerTests.testServerProblemsAreAskedAgainButSetupProblemsAreNot") { await PhotoReviewerTests().testServerProblemsAreAskedAgainButSetupProblemsAreNot() }
await runTest("PhotoReviewerTests.testTheNewKindsOfPhotographyReachThePrompt") { PhotoReviewerTests().testTheNewKindsOfPhotographyReachThePrompt() }
await runTest("PhotoReviewerTests.testReviewsAreSavedPerPhotoWithTheirRatings") { try PhotoReviewerTests().testReviewsAreSavedPerPhotoWithTheirRatings() }

await runTest("PreFilterTests.testSharpnessDropsWhenTheFrameIsBlurred") { PreFilterTests().testSharpnessDropsWhenTheFrameIsBlurred() }
await runTest("PreFilterTests.testSharpnessIsJudgedAgainstRecentFramesOfTheSameScene") { PreFilterTests().testSharpnessIsJudgedAgainstRecentFramesOfTheSameScene() }
await runTest("PreFilterTests.testTheSameViewMakesNoNewAutomaticCall") { PreFilterTests().testTheSameViewMakesNoNewAutomaticCall() }
await runTest("PreFilterTests.testEyesAreJudgedFromTheShapeOfTheLandmarks") { PreFilterTests().testEyesAreJudgedFromTheShapeOfTheLandmarks() }
await runTest("PreFilterTests.testTheFaceLandmarksRequestIsPinned") { PreFilterTests().testTheFaceLandmarksRequestIsPinned() }
await runTest("PreFilterTests.testSampleFacesIfGiven") { PreFilterTests().testSampleFacesIfGiven() }
await runTest("PreFilterTests.testPhotoReviewComparesOnlyNearbyPhotosOfTheSameScene") { PreFilterTests().testPhotoReviewComparesOnlyNearbyPhotosOfTheSameScene() }
await runTest("PreFilterTests.testClippingSaysWhatItWasMeasuredOnButThePromptIsUnchanged") { PreFilterTests().testClippingSaysWhatItWasMeasuredOnButThePromptIsUnchanged() }
await runTest("SettingsApplyTests.testFindingsTheCameraCanTakeGetApply") { SettingsApplyTests().testFindingsTheCameraCanTakeGetApply() }
await runTest("SettingsApplyTests.testOtherFindingsKeepTheirManualSteps") { SettingsApplyTests().testOtherFindingsKeepTheirManualSteps() }
await runTest("CoachViewTests.testTheViewIsComparedFrameToFrame") { CoachViewTests().testTheViewIsComparedFrameToFrame() }
await runTest("CoachViewTests.testOnlyThisViewsTipsGoWithIt") { CoachViewTests().testOnlyThisViewsTipsGoWithIt() }
await runTest("CoachViewTests.testThePromptSaysWhenTheViewChanged") { CoachViewTests().testThePromptSaysWhenTheViewChanged() }
await runTest("LensOptionTests.testTheBagBecomesOptionsWithTeleconvertersAndCropMode") { try LensOptionTests().testTheBagBecomesOptionsWithTeleconvertersAndCropMode() }
await runTest("LensRulesTests.testEachPhotoTypePicksFromTheBag") { try LensRulesTests().testEachPhotoTypePicksFromTheBag() }
await runTest("LensRulesTests.testTheLensOnTheCameraWinsACloseCall") { try LensRulesTests().testTheLensOnTheCameraWinsACloseCall() }
await runTest("LensRulesTests.testManualLensesAndTheRing") { try LensRulesTests().testManualLensesAndTheRing() }
await runTest("LensPickerTests.testThePromptListsOnlyYourLensesAndTheSchemaAllowsOnlyThem") { LensPickerTests().testThePromptListsOnlyYourLensesAndTheSchemaAllowsOnlyThem() }
await runTest("LensPickerTests.testAGoodPickIsUsed") { try await LensPickerTests().testAGoodPickIsUsed() }
await runTest("LensPickerTests.testALensYouDontOwnGetsOneMoreTryThenTheRulesPick") { try await LensPickerTests().testALensYouDontOwnGetsOneMoreTryThenTheRulesPick() }
await runTest("LensPickerTests.testAnApertureOutOfRangeIsDroppedWithoutAskingAgain") { try await LensPickerTests().testAnApertureOutOfRangeIsDroppedWithoutAskingAgain() }
await runTest("LensPickerTests.testNumbersFromNowhereGetOneMoreTryThenTheRulesReason") { try await LensPickerTests().testNumbersFromNowhereGetOneMoreTryThenTheRulesReason() }
await runTest("LensPickerTests.testWithoutAServerTheRulesPick") { try await LensPickerTests().testWithoutAServerTheRulesPick() }
await runTest("LensPickerTests.testAServerWithoutSchemaSupportIsAskedInWords") { try await LensPickerTests().testAServerWithoutSchemaSupportIsAskedInWords() }
await runTest("SkyCalcTests.testSunriseSunsetAndGoldenHoursMatchTheAlmanac") { SkyCalcTests().testSunriseSunsetAndGoldenHoursMatchTheAlmanac() }
await runTest("SkyCalcTests.testTheNightSkyMatchesTheAlmanac") { SkyCalcTests().testTheNightSkyMatchesTheAlmanac() }
await runTest("SkyCalcTests.testPolarNightAndMidnightSun") { SkyCalcTests().testPolarNightAndMidnightSun() }
await runTest("SkyCalcTests.testCompassDaysAndClock") { SkyCalcTests().testCompassDaysAndClock() }
await runTest("ShootPlaceTests.testCoordinatesAreRead") { ShootPlaceTests().testCoordinatesAreRead() }
await runTest("ShootPlaceTests.testRecentPlacesKeepTwentyNewestFirst") { try ShootPlaceTests().testRecentPlacesKeepTwentyNewestFirst() }
await runTest("ShootPlaceTests.testLookupOrder") { await ShootPlaceTests().testLookupOrder() }
await runTest("ShootWeatherTests.testTheRequestAndTheSavedReply") { try await ShootWeatherTests().testTheRequestAndTheSavedReply() }
await runTest("ShootWeatherTests.testRangeUnitsAndMarks") { try ShootWeatherTests().testRangeUnitsAndMarks() }
await runTest("StarLimitTests.testRulesAndBodies") { StarLimitTests().testRulesAndBodies() }
await runTest("StarLimitTests.testEachLensInTheBag") { try StarLimitTests().testEachLensInTheBag() }
await runTest("ShootPlanWriterTests.testTheFactsHoldEveryCard") { ShootPlanWriterTests().testTheFactsHoldEveryCard() }
await runTest("ShootPlanWriterTests.testNumbersAreCheckedAsWritten") { ShootPlanWriterTests().testNumbersAreCheckedAsWritten() }
await runTest("ShootPlanWriterTests.testAGoodPlanIsUsed") { try await ShootPlanWriterTests().testAGoodPlanIsUsed() }
await runTest("ShootPlanWriterTests.testOneMadeUpSentenceIsDroppedTwoGetAnotherTry") { await ShootPlanWriterTests().testOneMadeUpSentenceIsDroppedTwoGetAnotherTry() }
await runTest("ShootPlanWriterTests.testWithoutAServerTheTemplateWrites") { await ShootPlanWriterTests().testWithoutAServerTheTemplateWrites() }
await runTest("ShootPlanWriterTests.testAServerWithoutSchemaSupportIsAskedInWords") { await ShootPlanWriterTests().testAServerWithoutSchemaSupportIsAskedInWords() }

let failures = TestLog.shared.failureCount
print(failures == 0 ? "All \(TestLog.shared.testCount) tests passed" : "\(failures) checks failed")
exit(failures == 0 ? 0 : 1)
