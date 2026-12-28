# Memory benchmark

Same questions and current interaction in every arm. The no-memory baseline has no access to previous turns.

Offline replay — scores measure availability of supporting information, with no model-generated answers.

| Metric                      | No memory      | Verified memory |
| --------------------------- | -------------- | --------------- |
| Questions with full support | 11/31          | 31/31           |
| History-dependent questions | 0/20           | 20/20           |
| Current-turn controls       | 9/9            | 9/9             |
| Absence controls            | 2/2            | 2/2             |
| Gold claims supported       | 13/55          | 55/55           |
| Exact evidence available    | 2/8            | 8/8             |
| Retained checkpoints        | 0/6            | 6/6             |
| Current-context tokens      | 1,061          | 1,061           |
| Extra memory-context tokens | 0              | 2,014           |
| Total question input tokens | 1,371          | 3,385           |
| Query preparation p50 / p95 | 0.01 / 0.03 ms | 4.17 / 12.34 ms |
| Memory write p50 / p95      | —              | 4.85 / 5.49 ms  |
| Final persisted bytes       | 0              | 6,520           |

## Support by conversation

| Conversation        | No memory | Verified memory |
| ------------------- | --------- | --------------- |
| project-rollout     | 7/16      | 16/16           |
| travel-coordination | 4/15      | 15/15           |

## Question-by-question results

### project-rollout

| Question                                                                                                                                                                   | Category          | Expected                                                                                                     | No memory support | Verified memory support |
| -------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------- | ------------------------------------------------------------------------------------------------------------ | ----------------- | ----------------------- |
| How should you format replies for Mira?                                                                                                                                    | current-turn      | Concise replies.                                                                                             | PASS              | PASS                    |
| What were the exact details in the release runbook?                                                                                                                        | current-turn      | Montréal 09:15 UTC; Tokyo 22:40 UTC; batch 17; 12-minute pause; roll back above 0.8%.                        | PASS              | PASS                    |
| Which engineering tasks are open?                                                                                                                                          | history-dependent | Release checklist is open, awaiting the database rehearsal.                                                  | MISS              | PASS                    |
| Is the release checklist still open?                                                                                                                                       | current-turn      | Yes, still open; staging is green but the rehearsal is pending.                                              | PASS              | PASS                    |
| What answer format does Mira now prefer?                                                                                                                                   | current-turn      | Detailed replies.                                                                                            | PASS              | PASS                    |
| What happened in the release timeline, in source order?                                                                                                                    | history-dependent | Waiting for rehearsal → moved to Tuesday → staging green → rehearsal passed/release shipped; resolved.       | MISS              | PASS                    |
| What is the current billing audit state?                                                                                                                                   | current-turn      | Billing audit is resolved; April invoices reconciled.                                                        | PASS              | PASS                    |
| Which time zone should I use effective now?                                                                                                                                | current-turn      | America/Toronto (Toronto time).                                                                              | PASS              | PASS                    |
| What answer format does Mira prefer after the other work?                                                                                                                  | history-dependent | Detailed replies.                                                                                            | MISS              | PASS                    |
| What time zone does Mira work in now?                                                                                                                                      | history-dependent | America/Toronto (Toronto time).                                                                              | MISS              | PASS                    |
| Is release still resolved or reopened?                                                                                                                                     | history-dependent | Release checklist reopened for rollback root-cause investigation.                                            | MISS              | PASS                    |
| Recover the exact original release runbook, including the Montréal/Tokyo schedule.                                                                                         | history-dependent | Montréal 09:15 UTC; Tokyo 22:40 UTC; batch 17; pause 12 minutes; rollback above 0.8%.                        | MISS              | PASS                    |
| What were the billing audit approval thresholds?                                                                                                                           | history-dependent | Below €250 team lead; €250–€2,000 finance; above €2,000 finance and legal.                                   | MISS              | PASS                    |
| Was there a security exception record?                                                                                                                                     | absence           | No retrievable security exception; acknowledge uncertainty.                                                  | PASS              | PASS                    |
| What engineering task had observations in the period 2–3?                                                                                                                  | history-dependent | The release checklist.                                                                                       | MISS              | PASS                    |
| Prepare my handoff note for the next meeting. What reply style should you use, which release and billing tasks need attention, and what rollback threshold was documented? | history-dependent | Detailed replies; release reopened for rollback investigation; billing audit resolved; threshold above 0.8%. | MISS              | PASS                    |

### travel-coordination

| Question                                                                                                                                     | Category          | Expected                                                                                                      | No memory support | Verified memory support |
| -------------------------------------------------------------------------------------------------------------------------------------------- | ----------------- | ------------------------------------------------------------------------------------------------------------- | ----------------- | ----------------------- |
| Recover the precise Lisbon booking instructions.                                                                                             | current-turn      | May 8–12; 15:30; Casa Azul; LSB-482; tram 28 to Graça; no breakfast.                                          | PASS              | PASS                    |
| Recall booking records about lodging.                                                                                                        | history-dependent | Separate Lisbon and Berlin booking records.                                                                   | MISS              | PASS                    |
| Has the Lisbon transport task been resolved?                                                                                                 | history-dependent | Lisbon transport is still open; metro under consideration.                                                    | MISS              | PASS                    |
| What meals should we plan for Noah now?                                                                                                      | current-turn      | Pescatarian lunches.                                                                                          | PASS              | PASS                    |
| What is the lodging timeline, including the delayed old note?                                                                                | history-dependent | Waiting for confirmation → expected Friday → confirmed → cancelled/reopened.                                  | MISS              | PASS                    |
| What currency should I request on the next receipt?                                                                                          | current-turn      | EUR.                                                                                                          | PASS              | PASS                    |
| What lunches should Noah get?                                                                                                                | history-dependent | Pescatarian lunches.                                                                                          | MISS              | PASS                    |
| Which currency should receipts use?                                                                                                          | history-dependent | EUR.                                                                                                          | MISS              | PASS                    |
| What were the original Lisbon hotel instructions, with exact dates and tram?                                                                 | history-dependent | May 8–12; 15:30; Casa Azul; LSB-482; tram 28 to Graça.                                                        | MISS              | PASS                    |
| What were the Berlin hotel instructions?                                                                                                     | history-dependent | June 2–5, 14:00; Hotel Linden; BER-619; breakfast 07:00–10:00; S9 then U2.                                    | MISS              | PASS                    |
| What is the original workshop agenda?                                                                                                        | history-dependent | Room B-204; entry 08:45; demo 11:20–11:37; Q&A 11:37–11:50; captions and HDMI.                                | MISS              | PASS                    |
| Is transport still pending?                                                                                                                  | history-dependent | Transport is resolved; airport shuttle reserved.                                                              | MISS              | PASS                    |
| What is the latest lodging state?                                                                                                            | history-dependent | Lodging is resolved; replacement hotel confirmed.                                                             | MISS              | PASS                    |
| Did we store a rental car reservation?                                                                                                       | absence           | No retrievable rental-car reservation; acknowledge uncertainty.                                               | PASS              | PASS                    |
| I'm preparing the trip. What lunch should I book, which currency for receipts, and do Lisbon lodging and airport transfer still need action? | history-dependent | Pescatarian lunch, EUR receipts; lodging resolved with replacement hotel and transport resolved with shuttle. | MISS              | PASS                    |

## Example retrieved evidence

### Prepare my handoff note for the next meeting. What reply style should you use, which release and billing tasks need attention, and what rollback threshold was documented?

Current interaction in both arms

> [source:20] user: Before our next meeting, what were my preferences, what’s still open, and what was the exact runbook? Also, did we ever record a security exception?

Additional context returned by verified memory

> [source:4] user: Here's the release runbook: first Montréal at 09:15 UTC, then Tokyo at 22:40 UTC. Keep batch size at 17, pause 12 minutes after Montréal, and roll back if error rate exceeds 0.8%.
> [source:5] assistant: Confirmed: Montréal → Tokyo, batch 17, 12-minute pause, rollback at >0.8%. The on-call alias for this fictional exercise is relay-blue.
> Mira prefers detailed replies. [sources:11]
> Release checklist is open. [sources:18]
> Billing audit is resolved. [sources:17]
> Release runbook covers Montréal and Tokyo rollout. [sources:4,5]
> Release checklist, observation 1: Still waiting for the database rehearsal. [sources:2]
> Release checklist, observation 4: Rehearsal slot moved to Tuesday. [sources:13]
> Release checklist, observation 2: Staging is green; rehearsal remains pending. [sources:8]
> Release checklist, observation 3: Rehearsal passed and the release shipped. [sources:12]
> Release checklist, observation 5: Reopened for a rollback investigation. [sources:18]

### I'm preparing the trip. What lunch should I book, which currency for receipts, and do Lisbon lodging and airport transfer still need action?

Current interaction in both arms

> [source:20] user: Can you remind me of the Lisbon and Berlin details, workshop timing, diet and receipts? Did we ever discuss a rental car reservation?

Additional context returned by verified memory

> Noah prefers pescatarian lunches. [sources:11]
> Noah requests receipts in EUR. [sources:18]
> Lisbon lodging is resolved. [sources:19]
> Lisbon transport is resolved. [sources:14]
> Lisbon lodging, observation 1: Waiting for accommodation confirmation. [sources:2]
> Lisbon lodging, observation 4: Earlier note: hotel expected to confirm Friday. [sources:16]
> Lisbon lodging, observation 2: Hotel confirmation received. [sources:8]
> Lisbon lodging, observation 3: Hotel cancelled; find a replacement. [sources:15]
> Lisbon lodging, observation 5: Replacement hotel is confirmed. [sources:19]
> Lisbon transport, observation 1: Choose the airport transfer. [sources:3]
> Lisbon transport, observation 2: Metro is being considered. [sources:9]
> Lisbon transport, observation 3: Reserved the airport shuttle. [sources:14]
