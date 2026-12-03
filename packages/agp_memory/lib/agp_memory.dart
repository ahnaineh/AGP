/// Durable source, notebook and transactional write services for AGP.
library;

export 'src/arabic_search.dart' show foldArabicForSearch;
export 'src/chunk_search_models.dart';
export 'src/chunking.dart'
    show
        SourceChunk,
        chunkSource,
        chunkingVersion,
        e5MaxTokens,
        e5PrefixTokenOverhead,
        endsWithClauseBreak,
        estimateE5Tokens,
        isEmbeddingSplitSpace,
        isScalarBoundary,
        isSentenceEnd,
        maxChunkChars,
        maxChunkEstimatedTokens,
        words;
export 'src/database.dart' show archiveExecutor, archiveFormatVersion;
export 'src/memory_store.dart';
export 'src/models.dart';
export 'src/passage_language.dart';
export 'src/timestamps.dart' show isUtcOffset, parseTimestamp;

export 'src/answer_run.dart';
export 'src/memory_run.dart';
export 'src/evaluation.dart';

export 'src/embedding_encoder.dart';

export 'src/synthesis_worker.dart';
export 'src/synthesis_windows.dart';
