# HarborPulse: local E5 retrieval

Of 105 answerable questions, the top five passages covered all listed meetings and speakers for 77 lexical, 88 vector and 89 hybrid queries. Using whole meetings: 67 lexical, 77 vector and 86 hybrid.

On the separate 12-question fact-labelled subset, passage results contained all required facts for 9/12 in all three modes. Meeting results covered 9/12 lexical, 10/12 vector and 12/12 hybrid. Five meetings contain far more text than five passages. These are retrieval metrics, not generated-answer grades.

All 110 questions ran offline with 186 passage originals or 15 meeting originals. Use harborpulse_retrieval.py prepare, run local_retrieval/run.dart with the packet, install directory, fresh output directory and full revision SHA, then use harborpulse_retrieval.py score.
