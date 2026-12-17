CREATE TABLE ai_proposals (
	id TEXT NOT NULL PRIMARY KEY,
	source TEXT NOT NULL CHECK (source IN ('paste', 'file', 'bridge')),
	received_at INTEGER NOT NULL,
	text TEXT NOT NULL
) STRICT;

CREATE TABLE ai_proposal_decisions (
	proposal_id TEXT NOT NULL,
	change_id TEXT NOT NULL,
	decision TEXT NOT NULL CHECK (decision IN ('approved', 'rejected')),
	PRIMARY KEY (proposal_id, change_id)
) STRICT;
