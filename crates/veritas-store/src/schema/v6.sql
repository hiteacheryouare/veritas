-- Migration 6 (D85 Phase C): bills. What Veritas alone knows about a bill
-- (paused or ended, its own name and icon) is a bill, not schedule metadata.

ALTER TABLE schedule_meta RENAME TO bills;
