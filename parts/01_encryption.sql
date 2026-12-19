-- Part 1 of 6 - Encryption at rest: key hierarchy, encrypted columns, usp_Login, verification queries. Author: Abdullah Hamada
-- Course sections: 4.5 Encryption; 3.1-3.6 encrypted columns in the required schema

/* 1. Database and encryption hierarchy: DMK -> certificate -> AES-256 symmetric key */
USE master;
GO
IF DB_ID(N'SRMS_DB') IS NULL
    CREATE DATABASE SRMS_DB;
GO
USE SRMS_DB;
GO
CREATE MASTER KEY ENCRYPTION BY PASSWORD = '<DMK password>';
GO
CREATE CERTIFICATE SRMS_Certificate
WITH SUBJECT = 'SRMS data encryption certificate';
GO
CREATE SYMMETRIC KEY SRMS_AES_Key
WITH ALGORITHM = AES_256
ENCRYPTION BY CERTIFICATE SRMS_Certificate;
GO

/* 4. Encryption-at-rest login columns and MLS classification columns.
      Passwords stay salted SHA2-256 hashes; only the hash is encrypted at rest.
      MLS levels: Unclassified=0, Confidential=1, Secret=2, Top Secret=3.
      No Read Up: clearance must be >= record classification.
      No Write Down: clearance must be <= destination classification. */
IF COL_LENGTH('dbo.Users','Username_Encrypted') IS NULL
    ALTER TABLE dbo.Users ADD Username_Encrypted VARBINARY(MAX) NULL;
GO
IF COL_LENGTH('dbo.Users','PasswordHash_Encrypted') IS NULL
    ALTER TABLE dbo.Users ADD PasswordHash_Encrypted VARBINARY(MAX) NULL;
GO
OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;
UPDATE dbo.Users
SET Username_Encrypted = EncryptByKey(Key_GUID(N'SRMS_AES_Key'), CONVERT(NVARCHAR(50),Username)),
    PasswordHash_Encrypted = EncryptByKey(Key_GUID(N'SRMS_AES_Key'), PasswordHash)
WHERE Username_Encrypted IS NULL OR PasswordHash_Encrypted IS NULL;
CLOSE SYMMETRIC KEY SRMS_AES_Key;
GO
/* Remove the unencrypted hash column after the encrypted copy is populated. */
IF COL_LENGTH('dbo.Users','PasswordHash') IS NOT NULL
    ALTER TABLE dbo.Users DROP COLUMN PasswordHash;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Login
    @Username NVARCHAR(50), @Password NVARCHAR(200)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Salt VARBINARY(16), @StoredHash VARBINARY(32), @DecryptedHash VARBINARY(8000);
    SELECT @Salt=PasswordSalt FROM dbo.Users WHERE Username=@Username AND IsActive=1;
    IF @Salt IS NULL THROW 52001,'Invalid username or password.',1;

    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;
    SELECT @DecryptedHash = DecryptByKey(PasswordHash_Encrypted)
    FROM dbo.Users WHERE Username=@Username AND IsActive=1;
    CLOSE SYMMETRIC KEY SRMS_AES_Key;

    SET @StoredHash = CONVERT(VARBINARY(32),@DecryptedHash);
    IF @StoredHash IS NULL OR HASHBYTES('SHA2_256',CONVERT(VARBINARY(MAX),@Password)+@Salt) <> @StoredHash
        THROW 52002,'Invalid username or password.',1;

    SELECT Username,[Role],ClearanceLevel,StudentID,InstructorID
    FROM dbo.Users WHERE Username=@Username AND IsActive=1;
END;
GO

/* 11. Verification queries (optional, run after the install) */
SELECT * FROM dbo.SecurityLevels;
SELECT StudentID,FullName,Department,ClearanceLevel FROM dbo.Student;
SELECT Username,[Role],ClearanceLevel,StudentID FROM dbo.Users;
SELECT * FROM dbo.vw_PublicCourses;
SELECT * FROM dbo.RoleRequests;
GO
SELECT Username,[Role],ClearanceLevel,
       CASE WHEN Username_Encrypted IS NOT NULL THEN 'Encrypted' ELSE 'Missing' END AS UsernameEncryption,
       CASE WHEN PasswordHash_Encrypted IS NOT NULL THEN 'Encrypted' ELSE 'Missing' END AS PasswordHashEncryption
FROM dbo.Users;
SELECT StudentID,
       CASE WHEN StudentID_Encrypted IS NOT NULL THEN 'Encrypted' ELSE 'Missing' END AS StudentIDEncryption,
       CASE WHEN Phone_Encrypted IS NOT NULL THEN 'Encrypted' ELSE 'Missing' END AS PhoneEncryption
FROM dbo.Student;
SELECT GradeID,
       CASE WHEN GradeValue_Encrypted IS NOT NULL THEN 'Encrypted' ELSE 'Missing' END AS GradeEncryption,
       ClassificationLevel,IsPublished
FROM dbo.Grades;
SELECT GradeID,StudentID,CourseID,ClassificationLevel FROM dbo.PublishedGrades;
GO
/* Demonstration tests: uncomment and run one statement at a time. */
/* Expected allowed: instructor1 (clearance 2) reads Secret (level 2). */
-- EXEC dbo.usp_CheckMLSAccess N'instructor1',2,N'READ';
/* Expected blocked: student1 (clearance 1) reads Secret (level 2). */
-- EXEC dbo.usp_CheckMLSAccess N'student1',2,N'READ';
/* Expected blocked: admin1 (clearance 2) writes Confidential (level 1): No Write Down. */
-- EXEC dbo.usp_CheckMLSAccess N'admin1',1,N'WRITE';
/* Expected blocked: Secret -> Confidential downward flow. */
-- EXEC dbo.usp_CheckInformationFlow N'instructor1',2,1;
/* Login test: all demo users use <demo password>. */
-- EXEC dbo.usp_Login N'instructor1',N'<demo password>';
-- Expected: Guest can see public course information through the procedure.
-- EXEC dbo.usp_GetPublicCourses;
-- Expected: TA cannot execute the grade procedure (permission denied).
-- EXECUTE AS USER = 'TA'; EXEC dbo.usp_GetGrades N'ta1'; REVERT;
-- Expected: Student cannot retrieve a course average (role check / permission).
-- EXEC dbo.usp_GetCourseAverage N'student1', 1;
-- Expected: aggregate blocked if fewer than 3 DISTINCT students have published grades.
-- EXEC dbo.usp_GetCourseAverage N'instructor1', 1;
/* View-filter smoke tests: run each block separately in SSMS.
   Each test should show only the current principal's permitted rows. */
-- EXECUTE AS USER=N'student1';
-- SELECT * FROM dbo.vw_StudentOwnProfile;
-- SELECT * FROM dbo.vw_StudentPublishedGrades;
-- REVERT;
-- EXECUTE AS USER=N'ta1';
-- SELECT * FROM dbo.vw_TA_Attendance;
-- REVERT;

/* Confirm the GUI account-management procedures are installed. */
SELECT ProcedureName,
       CASE WHEN OBJECT_ID(N'dbo.' + ProcedureName, N'P') IS NULL THEN N'MISSING' ELSE N'READY' END AS Status
FROM (VALUES (N'usp_AdminCreateUser'),
             (N'usp_AdminGetUserDetails'),
             (N'usp_AdminUpdateAccount'),
             (N'usp_AdminDeleteUser'),
             (N'usp_AdminListUsers')) AS RequiredProcedures(ProcedureName);
GO

/* IMPORTANT SECURITY LIMITATION:
   The desktop application currently uses one Windows-integrated SQL connection
   and passes the application username as a procedure parameter. This is suitable
   for a controlled classroom demonstration, but is NOT a production identity
   boundary: a person who can execute the procedures directly may try to supply
   another username. For production, use individual SQL/Windows principals mapped
   to the five database roles, or replace the shared connection with a server-
   validated session-token design and revoke direct procedure execution. */


/* 11. Remove the demonstration logins so only the six team accounts remain. */
SET XACT_ABORT ON;
BEGIN TRY
    BEGIN TRANSACTION;
    UPDATE dbo.CourseAssignments
    SET TAUsername = N'mariam_mohamed'
    WHERE TAUsername IN (N'admin1',N'instructor1',N'ta1',N'student1',N'guest1');
    DELETE FROM dbo.RoleRequests
    WHERE Username IN (N'admin1',N'instructor1',N'ta1',N'student1',N'guest1',N'Mariam');
    DELETE FROM dbo.UserProfiles
    WHERE Username IN (N'admin1',N'instructor1',N'ta1',N'student1',N'guest1',N'Mariam');
    DELETE FROM dbo.Users
    WHERE Username IN (N'admin1',N'instructor1',N'ta1',N'student1',N'guest1',N'Mariam');
    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO

SELECT Username, [Role], ClearanceLevel, StudentID, InstructorID, IsActive
FROM dbo.Users
ORDER BY Username;
GO
