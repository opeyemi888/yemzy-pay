# YEMZY PAY AI knowledge workflow

YEMZY AI uses the published documents in the private Supabase knowledge store. It does not learn automatically from unreviewed chats or draft documents.

## Updating knowledge when a feature changes

1. Finish and verify the YEMZY PAY feature on the development branch.
2. Write or revise a document with the feature's actual behaviour, steps, plan availability, limits, permissions, edge cases and troubleshooting.
3. Save it as `draft` while it is being reviewed.
4. Have the official founder review the content against the shipped implementation.
5. Publish it using the founder-only `upsert_yemzy_ai_knowledge_document` RPC.
6. The next AI request can retrieve the published version immediately; no model retraining is required.

## Document fields

- `slug`: stable lowercase kebab-case identifier.
- `title`: readable feature or policy name.
- `category`: product area.
- `content`: verified instructions and limitations.
- `status`: `draft`, `published`, or `retired`.
- `version`: incremented when the document is updated. Every version's content, status and author are retained in the private version-history table and can be reviewed by the founder.

Only published documents are searchable by the AI. Draft and retired documents are excluded.

## Safety rules

- Never document or ask for passwords, PINs, OTPs, API keys or recovery codes.
- Never publish assumptions as product behaviour.
- Never include customer-specific records or private business data in general product documentation.
- Update or retire documentation when the feature changes so the AI does not rely on stale instructions.
- If a customer asks about a feature with no matching published documentation, the assistant must escalate rather than guess.
