# qamar-pilot-long

The same four meetings and 34 questions as `qamar-pilot`, at realistic length.
Each original meeting is kept intact at its original timestamps (so every gold
answer and time-in-meeting question is unchanged), followed by about 35
minutes of the same people discussing other business: hiring, the older
grocery app, office lease, investor update, security audit and so on. That
adds 1,499 turns; each meeting is now 35–42k characters.

The continuation was written by `anthropic/claude-sonnet-5.5` under an explicit
list of forbidden topics (fees, couriers, pharmacies, medication, payment
providers, the pilot, load tests, tickets, the lawyer, and so on), then checked
mechanically for leakage. The remaining matches are deliberate, realistic
confusers that change no gold answer: an app "launch crash", a job candidate
surnamed Haddad, a $40/month tool subscription, a grocery-support "free
delivery next order" gesture, and a friend who is "not a courier".

Use it to test what short benchmarks cannot: ranking among many similar
passages, context limits, and plain-text ingestion of whole meetings.
