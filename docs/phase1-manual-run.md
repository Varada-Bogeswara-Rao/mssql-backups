# Phase 1: Manual backup, verify, restore, CHECKDB run

## Goal
Run every step of the future tool by hand against AdventureWorks2022 so each command is understood before scripting it.

## Commands run

### 1. Switch to FULL recovery and take a full backup
```sql
ALTER DATABASE AdventureWorks2022 SET RECOVERY FULL;
BACKUP DATABASE AdventureWorks2022
TO DISK = '/var/opt/mssql/backup/AdventureWorks2022_full.bak'
WITH INIT, COMPRESSION, CHECKSUM, STATS = 10;
```

### 2. Change data, then differential backup
```sql
UPDATE Production.Product SET ListPrice = ListPrice + 1
WHERE ProductID BETWEEN 700 AND 710;
BACKUP DATABASE AdventureWorks2022
TO DISK = '/var/opt/mssql/backup/AdventureWorks2022_diff.bak'
WITH DIFFERENTIAL, INIT, COMPRESSION, CHECKSUM, STATS = 10;
```

### 3. Change data, then log backup
```sql
UPDATE Production.Product SET ListPrice = ListPrice + 1
WHERE ProductID BETWEEN 711 AND 720;
BACKUP LOG AdventureWorks2022
TO DISK = '/var/opt/mssql/backup/AdventureWorks2022_log.trn'
WITH INIT, COMPRESSION, CHECKSUM, STATS = 10;
```

### 4. Verify each file
```sql
RESTORE HEADERONLY FROM DISK = '/var/opt/mssql/backup/AdventureWorks2022_full.bak';
RESTORE VERIFYONLY FROM DISK = '/var/opt/mssql/backup/AdventureWorks2022_full.bak' WITH CHECKSUM;
RESTORE VERIFYONLY FROM DISK = '/var/opt/mssql/backup/AdventureWorks2022_diff.bak' WITH CHECKSUM;
RESTORE VERIFYONLY FROM DISK = '/var/opt/mssql/backup/AdventureWorks2022_log.trn' WITH CHECKSUM;
```

### 5. Restore full backup as scratch database
```sql
RESTORE DATABASE AdventureWorks_verify
FROM DISK = '/var/opt/mssql/backup/AdventureWorks2022_full.bak'
WITH MOVE 'AdventureWorks2022'     TO '/var/opt/mssql/data/AdventureWorks_verify.mdf',
     MOVE 'AdventureWorks2022_log' TO '/var/opt/mssql/data/AdventureWorks_verify_log.ldf',
     CHECKSUM, RECOVERY, STATS = 10;
SELECT COUNT(*) FROM AdventureWorks_verify.Sales.SalesOrderDetail;
```

### 6. Integrity check on the restored copy
```sql
DBCC CHECKDB (AdventureWorks_verify) WITH NO_INFOMSGS, ALL_ERRORMSGS;
```

### 7. Drop the scratch database
```sql
USE master;
ALTER DATABASE AdventureWorks_verify SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
DROP DATABASE AdventureWorks_verify;
```

### 8. Corruption drill (on a copy only)
```bash
sudo cp /var/opt/mssql/backup/AdventureWorks2022_full.bak /var/opt/mssql/backup/AdventureWorks2022_corrupt.bak
sudo dd if=/dev/urandom of=/var/opt/mssql/backup/AdventureWorks2022_corrupt.bak bs=1 count=64 seek=5000000 conv=notrunc
sudo chown mssql:mssql /var/opt/mssql/backup/AdventureWorks2022_corrupt.bak
sudo mv /var/opt/mssql/backup/AdventureWorks2022_corrupt.bak /var/opt/mssql/backup/corrupt_test_fixture.bak
```

## Results

### Backup sizes
| Type | Uncompressed | On disk (compressed) |
|---|---|---|
| Full (D) | 200.08 MB | 49.78 MB |
| Differential (I) | 3.08 MB | 0.19 MB |
| Log (L) | 0.08 MB | 0.02 MB |

All three: `has_backup_checksums = 1`, `is_damaged = 0`.

### Verification
- `RESTORE VERIFYONLY ... WITH CHECKSUM` on full, differential and log: all returned "The backup set on file 1 is valid."
- HEADERONLY on the full backup: BackupType 1, Compressed 1, HasBackupChecksums 1, RecoveryModel FULL, run by labuser.

### Scratch restore
- AdventureWorks_verify: ONLINE, SalesOrderDetail count 121317 (matches the original).
- Restore time: ___ seconds (from the Messages tab: "processed N pages in X seconds")

### DBCC CHECKDB
- Clean: "Commands completed successfully", no errors. Completed 2026-12-03 20:29.

### Corruption test
Overwrote 64 bytes in a copy of the full backup. File size was unchanged, but VERIFYONLY caught it:

| Error | Meaning | Likely cause |
|---|---|---|
| Msg 3201, OS error 5 (Access denied) | Could not open the file | Wrong owner or SELinux label (my copy was owned by root) |
| Msg 3203, error 13 (data is invalid) | File opened but contents are damaged | Corruption, truncated copy, bad disk |

## Problems and fixes
| Problem | Cause | Fix |
|---|---|---|
| Msg 3702, cannot drop AdventureWorks_verify | Another session was still using it | `SET SINGLE_USER WITH ROLLBACK IMMEDIATE`, then drop. Use this in the tool's cleanup step. |
| Msg 3201, OS error 5 on the corrupt copy | `sudo cp` made the file owned by root | `chown mssql:mssql` and `restorecon` |

## Lessons for the tool
- Use `WITH CHECKSUM` on both BACKUP and VERIFYONLY.
- A passing VERIFYONLY is not proof of a working restore, so the tool also restores to a scratch database and runs CHECKDB.
- Distinguish "could not open file" (3201) from "file damaged" (3203) in alerts.
- Cleanup must force-drop the scratch database in case a session holds it.
- Files created with sudo need `chown mssql:mssql`.
