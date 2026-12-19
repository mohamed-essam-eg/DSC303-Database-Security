/*
SRMS - reset and install (project discussion copy)

WARNING: this drops the existing SRMS_DB database and everything in it, then installs from scratch.
Run it top to bottom in SSMS as a SQL Server administrator.

Use this when you need a clean database, for example before a demo.
The plain install script (SRMS_SQL_Clean_For_Discussion.sql) is the one to run on a server
where SRMS_DB does not exist yet.

This copy has the Guest role renamed to GuestRole, because Guest is reserved in SQL Server.
*/

USE master;
GO
IF DB_ID(N'SRMS_DB') IS NOT NULL
BEGIN
    ALTER DATABASE SRMS_DB SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE SRMS_DB;
END
GO

/*
SRMS - cleaned installation script (project discussion copy)

Fresh install: run this once, top to bottom, in SSMS as a SQL Server administrator.
The script creates SRMS_DB itself, so it is not meant to run over an existing database.

What it installs, in this order:
  1. Database SRMS_DB and the encryption hierarchy (DMK -> certificate -> AES-256 key)
  2. Classification levels and the project schema (12 tables)
  3. Sample records: demo students, instructor, courses, grades and attendance
  4. Encryption-at-rest login columns and the MLS classification columns
  5. Database roles Admin/Instructor/TA/Student/GuestRole, their DENY permissions,
     and the demo database principals
  6. Restricted views
  7. Stored procedures: login, MLS, flow control, grades, attendance, profiles,
     role requests, and Admin account management
  8. Role permissions on the views and the procedures
  9. Demo data links and the Confidential release copies
 10. Team test accounts: six logins, all using <TEAM_PASSWORD>

Demo accounts admin1 / instructor1 / ta1 / student1 / guest1 use <DEMO_PASSWORD>.
They are deactivated, not deleted, when the team test accounts are seeded.
*/

/* 1. Database and encryption hierarchy: DMK -> certificate -> AES-256 symmetric key */
USE master;
GO
IF DB_ID(N'SRMS_DB') IS NULL
    CREATE DATABASE SRMS_DB;
GO
USE SRMS_DB;
GO
CREATE MASTER KEY ENCRYPTION BY PASSWORD = '<DMK_PASSWORD>';
GO
CREATE CERTIFICATE SRMS_Certificate
WITH SUBJECT = 'SRMS data encryption certificate';
GO
CREATE SYMMETRIC KEY SRMS_AES_Key
WITH ALGORITHM = AES_256
ENCRYPTION BY CERTIFICATE SRMS_Certificate;
GO

/* 2. Classification values (U=0, C=1, S=2, TS=3) and the project schema */
CREATE TABLE dbo.SecurityLevels
(
    LevelID INT PRIMARY KEY,
    LevelName NVARCHAR(20) NOT NULL UNIQUE
);
INSERT INTO dbo.SecurityLevels(LevelID, LevelName)
VALUES (0,N'Unclassified'),(1,N'Confidential'),(2,N'Secret'),(3,N'Top Secret');
GO

CREATE TABLE dbo.Student
(
    StudentID INT NOT NULL PRIMARY KEY,
    StudentID_Encrypted VARBINARY(MAX) NULL,
    FullName NVARCHAR(100) NOT NULL,
    Email NVARCHAR(100) NULL,
    Phone_Encrypted VARBINARY(MAX) NULL,
    DOB DATE NULL,
    Department NVARCHAR(50) NOT NULL,
    ClearanceLevel INT NOT NULL CONSTRAINT DF_Student_Clearance DEFAULT 1,
    CONSTRAINT FK_Student_Level FOREIGN KEY(ClearanceLevel) REFERENCES dbo.SecurityLevels(LevelID)
);
GO
CREATE TABLE dbo.Instructor
(
    InstructorID INT NOT NULL PRIMARY KEY,
    FullName NVARCHAR(100) NOT NULL,
    Email NVARCHAR(100) NULL,
    ClearanceLevel INT NOT NULL CONSTRAINT DF_Instructor_Clearance DEFAULT 2,
    CONSTRAINT FK_Instructor_Level FOREIGN KEY(ClearanceLevel) REFERENCES dbo.SecurityLevels(LevelID)
);
GO
CREATE TABLE dbo.Course
(
    CourseID INT IDENTITY(1,1) PRIMARY KEY,
    CourseName NVARCHAR(100) NOT NULL,
    Description NVARCHAR(MAX) NULL,
    PublicInfo NVARCHAR(MAX) NULL,
    ClassificationLevel INT NOT NULL CONSTRAINT DF_Course_Class DEFAULT 0,
    CONSTRAINT FK_Course_Level FOREIGN KEY(ClassificationLevel) REFERENCES dbo.SecurityLevels(LevelID)
);
GO
CREATE TABLE dbo.CourseAssignments
(
    CourseID INT NOT NULL,
    InstructorID INT NOT NULL,
    TAUsername NVARCHAR(50) NULL,
    CONSTRAINT PK_CourseAssignments PRIMARY KEY(CourseID, InstructorID),
    CONSTRAINT FK_CA_Course FOREIGN KEY(CourseID) REFERENCES dbo.Course(CourseID),
    CONSTRAINT FK_CA_Instructor FOREIGN KEY(InstructorID) REFERENCES dbo.Instructor(InstructorID)
);
GO
CREATE TABLE dbo.Grades
(
    GradeID INT IDENTITY(1,1) PRIMARY KEY,
    StudentID INT NOT NULL,
    StudentID_Encrypted VARBINARY(MAX) NULL,
    CourseID INT NOT NULL,
    GradeValue_Encrypted VARBINARY(MAX) NOT NULL,
    DateEntered DATETIME2 NOT NULL CONSTRAINT DF_Grades_Date DEFAULT SYSDATETIME(),
    IsPublished BIT NOT NULL CONSTRAINT DF_Grades_Published DEFAULT 0,
    ClassificationLevel INT NOT NULL CONSTRAINT DF_Grades_Class DEFAULT 2,
    EnteredBy NVARCHAR(50) NOT NULL,
    CONSTRAINT FK_Grades_Student FOREIGN KEY(StudentID) REFERENCES dbo.Student(StudentID),
    CONSTRAINT FK_Grades_Course FOREIGN KEY(CourseID) REFERENCES dbo.Course(CourseID),
    CONSTRAINT FK_Grades_Level FOREIGN KEY(ClassificationLevel) REFERENCES dbo.SecurityLevels(LevelID)
);
GO
CREATE TABLE dbo.Attendance
(
    AttendanceID INT IDENTITY(1,1) PRIMARY KEY,
    StudentID INT NOT NULL,
    CourseID INT NOT NULL,
    Status BIT NOT NULL,
    DateRecorded DATETIME2 NOT NULL CONSTRAINT DF_Attendance_Date DEFAULT SYSDATETIME(),
    ClassificationLevel INT NOT NULL CONSTRAINT DF_Attendance_Class DEFAULT 2,
    RecordedBy NVARCHAR(50) NOT NULL,
    CONSTRAINT FK_Attendance_Student FOREIGN KEY(StudentID) REFERENCES dbo.Student(StudentID),
    CONSTRAINT FK_Attendance_Course FOREIGN KEY(CourseID) REFERENCES dbo.Course(CourseID),
    CONSTRAINT FK_Attendance_Level FOREIGN KEY(ClassificationLevel) REFERENCES dbo.SecurityLevels(LevelID)
);
GO
/* Password is stored as salted SHA2-256 hash (not reversible encryption). */
CREATE TABLE dbo.Users
(
    Username NVARCHAR(50) NOT NULL PRIMARY KEY,
    PasswordHash VARBINARY(32) NOT NULL,
    PasswordSalt VARBINARY(16) NOT NULL,
    [Role] NVARCHAR(20) NOT NULL,
    ClearanceLevel INT NOT NULL,
    StudentID INT NULL,
    InstructorID INT NULL,
    IsActive BIT NOT NULL CONSTRAINT DF_Users_Active DEFAULT 1,
    CONSTRAINT CK_Users_Role CHECK ([Role] IN (N'Admin',N'Instructor',N'TA',N'Student',N'Guest')),
    CONSTRAINT FK_Users_Level FOREIGN KEY(ClearanceLevel) REFERENCES dbo.SecurityLevels(LevelID),
    CONSTRAINT FK_Users_Student FOREIGN KEY(StudentID) REFERENCES dbo.Student(StudentID),
    CONSTRAINT FK_Users_Instructor FOREIGN KEY(InstructorID) REFERENCES dbo.Instructor(InstructorID)
);
GO

/* Role upgrade requests (project Part B) */
CREATE TABLE dbo.RoleRequests
(
    RequestID INT IDENTITY(1,1) PRIMARY KEY,
    Username NVARCHAR(50) NOT NULL,
    CurrentRole NVARCHAR(20) NOT NULL,
    RequestedRole NVARCHAR(20) NOT NULL,
    Reason NVARCHAR(500) NOT NULL,
    Comments NVARCHAR(500) NULL,
    RequestDate DATETIME2 NOT NULL CONSTRAINT DF_RoleRequests_Date DEFAULT SYSDATETIME(),
    [Status] NVARCHAR(20) NOT NULL CONSTRAINT DF_RoleRequests_Status DEFAULT N'Pending',
    ReviewedBy NVARCHAR(50) NULL,
    ReviewDate DATETIME2 NULL,
    CONSTRAINT FK_RoleRequests_User FOREIGN KEY(Username) REFERENCES dbo.Users(Username),
    CONSTRAINT CK_RoleRequests_Status CHECK ([Status] IN (N'Pending',N'Approved',N'Denied')),
    CONSTRAINT CK_RoleRequests_Role CHECK (RequestedRole IN (N'TA',N'Instructor'))
);
GO

IF OBJECT_ID('dbo.PublishedGrades','U') IS NULL
BEGIN
    CREATE TABLE dbo.PublishedGrades
    (
        PublishedGradeID INT IDENTITY(1,1) PRIMARY KEY,
        GradeID INT NOT NULL UNIQUE,
        StudentID INT NOT NULL,
        CourseID INT NOT NULL,
        PublishedValue_Encrypted VARBINARY(MAX) NOT NULL,
        ClassificationLevel INT NOT NULL CONSTRAINT DF_PublishedGrades_Class DEFAULT(1),
        PublishedAt DATETIME2 NOT NULL CONSTRAINT DF_PublishedGrades_Date DEFAULT SYSDATETIME(),
        CONSTRAINT FK_PG_Grade FOREIGN KEY(GradeID) REFERENCES dbo.Grades(GradeID),
        CONSTRAINT FK_PG_Student FOREIGN KEY(StudentID) REFERENCES dbo.Student(StudentID),
        CONSTRAINT FK_PG_Course FOREIGN KEY(CourseID) REFERENCES dbo.Course(CourseID),
        CONSTRAINT FK_PG_Level FOREIGN KEY(ClassificationLevel) REFERENCES dbo.SecurityLevels(LevelID),
        CONSTRAINT CK_PG_Confidential CHECK(ClassificationLevel=1)
    );
END;
GO

IF OBJECT_ID('dbo.StudentAttendanceRelease','U') IS NULL
BEGIN
    CREATE TABLE dbo.StudentAttendanceRelease
    (
        ReleaseID INT IDENTITY(1,1) PRIMARY KEY,
        AttendanceID INT NOT NULL UNIQUE,
        StudentID INT NOT NULL,
        CourseID INT NOT NULL,
        Status BIT NOT NULL,
        DateRecorded DATETIME2 NOT NULL,
        ClassificationLevel INT NOT NULL CONSTRAINT DF_StudentAttendanceRelease_Class DEFAULT(1),
        CONSTRAINT FK_SAR_Attendance FOREIGN KEY(AttendanceID) REFERENCES dbo.Attendance(AttendanceID),
        CONSTRAINT FK_SAR_Student FOREIGN KEY(StudentID) REFERENCES dbo.Student(StudentID),
        CONSTRAINT FK_SAR_Course FOREIGN KEY(CourseID) REFERENCES dbo.Course(CourseID),
        CONSTRAINT FK_SAR_Level FOREIGN KEY(ClassificationLevel) REFERENCES dbo.SecurityLevels(LevelID),
        CONSTRAINT CK_SAR_Confidential CHECK(ClassificationLevel=1)
    );
END;
GO

IF OBJECT_ID(N'dbo.UserProfiles', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.UserProfiles
    (
        Username NVARCHAR(50) NOT NULL PRIMARY KEY,
        FullName NVARCHAR(100) NOT NULL,
        Email NVARCHAR(100) NULL,
        Phone_Encrypted VARBINARY(MAX) NULL,
        DOB DATE NULL,
        Department NVARCHAR(50) NULL,
        UpdatedAt DATETIME2 NOT NULL CONSTRAINT DF_UserProfiles_UpdatedAt DEFAULT SYSDATETIME(),
        CONSTRAINT FK_UserProfiles_Users FOREIGN KEY(Username) REFERENCES dbo.Users(Username)
    );
END;
GO

/* 3. Sample records: demo students, instructor, courses, grades, attendance.
      Demo password for every demo account: <DEMO_PASSWORD> */
INSERT INTO dbo.Student(StudentID,FullName,Email,Phone_Encrypted,DOB,Department,ClearanceLevel)
VALUES (1001,N'Asser Ali',N'asser@example.com',NULL,'2004-02-12',N'Computers',1),
       (1002,N'Mona Ahmed',N'mona@example.com',NULL,'2003-08-21',N'Computers',1),
       (1003,N'Fatma Samir',N'fatma@example.com',NULL,'2004-05-17',N'Information Systems',1),
       (1004,N'Gehad Omar',N'gehad@example.com',NULL,'2003-11-09',N'Computers',1);
INSERT INTO dbo.Instructor(InstructorID,FullName,Email,ClearanceLevel)
VALUES (501,N'Dr. Hany',N'hany@example.com',2);
INSERT INTO dbo.Course(CourseName,Description,PublicInfo,ClassificationLevel)
VALUES (N'Database Security',N'Database security course',N'Course: Database Security. Contact the faculty for registration.',0),
       (N'Data Analysis',N'Introduction to data analysis',N'Course: Data Analysis. Contact the faculty for registration.',0);
INSERT INTO dbo.CourseAssignments(CourseID,InstructorID,TAUsername)
VALUES (1,501,N'ta1'),(2,501,N'ta1');
GO
OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;
UPDATE dbo.Student
SET StudentID_Encrypted = EncryptByKey(Key_GUID(N'SRMS_AES_Key'), CONVERT(NVARCHAR(20),StudentID)),
    Phone_Encrypted = EncryptByKey(Key_GUID(N'SRMS_AES_Key'), CONVERT(NVARCHAR(20),N'01000000000'));
CLOSE SYMMETRIC KEY SRMS_AES_Key;
GO
/* Insert demo users with a unique salt per account. */
DECLARE @Salt VARBINARY(16);
SET @Salt = CRYPT_GEN_RANDOM(16);
INSERT dbo.Users(Username,PasswordHash,PasswordSalt,[Role],ClearanceLevel)
VALUES (N'admin1',HASHBYTES('SHA2_256',CONVERT(VARBINARY(MAX),N'<DEMO_PASSWORD>')+@Salt),@Salt,N'Admin',3);
SET @Salt = CRYPT_GEN_RANDOM(16);
INSERT dbo.Users(Username,PasswordHash,PasswordSalt,[Role],ClearanceLevel)
VALUES (N'instructor1',HASHBYTES('SHA2_256',CONVERT(VARBINARY(MAX),N'<DEMO_PASSWORD>')+@Salt),@Salt,N'Instructor',2);
SET @Salt = CRYPT_GEN_RANDOM(16);
INSERT dbo.Users(Username,PasswordHash,PasswordSalt,[Role],ClearanceLevel)
VALUES (N'ta1',HASHBYTES('SHA2_256',CONVERT(VARBINARY(MAX),N'<DEMO_PASSWORD>')+@Salt),@Salt,N'TA',1);
SET @Salt = CRYPT_GEN_RANDOM(16);
INSERT dbo.Users(Username,PasswordHash,PasswordSalt,[Role],ClearanceLevel,StudentID)
VALUES (N'student1',HASHBYTES('SHA2_256',CONVERT(VARBINARY(MAX),N'<DEMO_PASSWORD>')+@Salt),@Salt,N'Student',1,1001);
SET @Salt = CRYPT_GEN_RANDOM(16);
INSERT dbo.Users(Username,PasswordHash,PasswordSalt,[Role],ClearanceLevel)
VALUES (N'guest1',HASHBYTES('SHA2_256',CONVERT(VARBINARY(MAX),N'<DEMO_PASSWORD>')+@Salt),@Salt,N'Guest',0);
GO
OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;
INSERT dbo.Grades(StudentID,StudentID_Encrypted,CourseID,GradeValue_Encrypted,IsPublished,EnteredBy)
SELECT 1001,EncryptByKey(Key_GUID(N'SRMS_AES_Key'),N'1001'),1,
       EncryptByKey(Key_GUID(N'SRMS_AES_Key'),N'85.50'),1,N'instructor1'
UNION ALL
SELECT 1002,EncryptByKey(Key_GUID(N'SRMS_AES_Key'),N'1002'),1,
       EncryptByKey(Key_GUID(N'SRMS_AES_Key'),N'91.00'),1,N'instructor1'
UNION ALL
SELECT 1003,EncryptByKey(Key_GUID(N'SRMS_AES_Key'),N'1003'),1,
       EncryptByKey(Key_GUID(N'SRMS_AES_Key'),N'78.00'),1,N'instructor1';
CLOSE SYMMETRIC KEY SRMS_AES_Key;
GO
INSERT dbo.Attendance(StudentID,CourseID,Status,RecordedBy)
VALUES (1001,1,1,N'ta1'),(1002,1,1,N'ta1'),(1003,1,0,N'ta1'),(1004,1,1,N'ta1');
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
IF COL_LENGTH('dbo.Student','ClassificationLevel') IS NULL
BEGIN
    ALTER TABLE dbo.Student ADD ClassificationLevel INT NOT NULL
        CONSTRAINT DF_Student_DataClass DEFAULT(1);
    ALTER TABLE dbo.Student ADD CONSTRAINT FK_Student_DataClass
        FOREIGN KEY(ClassificationLevel) REFERENCES dbo.SecurityLevels(LevelID);
END;
GO
IF COL_LENGTH('dbo.Instructor','ClassificationLevel') IS NULL
BEGIN
    ALTER TABLE dbo.Instructor ADD ClassificationLevel INT NOT NULL
        CONSTRAINT DF_Instructor_DataClass DEFAULT(1);
    ALTER TABLE dbo.Instructor ADD CONSTRAINT FK_Instructor_DataClass
        FOREIGN KEY(ClassificationLevel) REFERENCES dbo.SecurityLevels(LevelID);
END;
GO
/* Active roles that must edit/read Secret records operate at Secret clearance.
   Admin is assigned Secret (2), not Top Secret (3), so it can edit Secret grades
   without violating No Write Down. Top Secret remains available as level 3. */
UPDATE dbo.Users SET ClearanceLevel=2 WHERE [Role] IN (N'Admin',N'Instructor',N'TA');
GO

/* 5. Database roles, least-privilege DENY permissions, and the demo database principals */
CREATE ROLE Admin;
CREATE ROLE Instructor;
CREATE ROLE TA;
CREATE ROLE Student;
/* The database role is named GuestRole rather than Guest: every database already
   has a built-in user named guest, so creating a role with that name collides with
   it, and the GRANT/DENY/ALTER ROLE statements that follow would silently target
   the built-in guest user instead of the role. The application role string stays
   'Guest' in dbo.Users, in the stored procedures and in the GUI. */
CREATE ROLE GuestRole;
GO

/* Direct table access is blocked; users work through the approved views and procedures. */
DENY SELECT, INSERT, UPDATE, DELETE ON dbo.Student TO GuestRole;
DENY SELECT, INSERT, UPDATE, DELETE ON dbo.Instructor TO GuestRole;
DENY SELECT, INSERT, UPDATE, DELETE ON dbo.Grades TO Student,TA,GuestRole;
DENY SELECT, INSERT, UPDATE, DELETE ON dbo.Attendance TO Student,TA,GuestRole;
DENY SELECT, INSERT, UPDATE, DELETE ON dbo.PublishedGrades TO Student,TA,GuestRole;
DENY SELECT, INSERT, UPDATE, DELETE ON dbo.StudentAttendanceRelease TO Student,TA,GuestRole;
DENY SELECT, INSERT, UPDATE, DELETE ON dbo.Users TO Instructor,TA,Student,GuestRole;
GO

/* Database principals for the five roles, for the SSMS role/permission demonstration.
   These WITHOUT LOGIN users are not used by the desktop GUI, which authenticates
   through dbo.Users and the stored procedures. */
IF DATABASE_PRINCIPAL_ID(N'SRMS_Admin_User') IS NULL CREATE USER SRMS_Admin_User WITHOUT LOGIN;
IF DATABASE_PRINCIPAL_ID(N'SRMS_Instructor_User') IS NULL CREATE USER SRMS_Instructor_User WITHOUT LOGIN;
IF DATABASE_PRINCIPAL_ID(N'SRMS_TA_User') IS NULL CREATE USER SRMS_TA_User WITHOUT LOGIN;
IF DATABASE_PRINCIPAL_ID(N'SRMS_Student_User') IS NULL CREATE USER SRMS_Student_User WITHOUT LOGIN;
IF DATABASE_PRINCIPAL_ID(N'SRMS_Guest_User') IS NULL CREATE USER SRMS_Guest_User WITHOUT LOGIN;
GO
ALTER ROLE Admin ADD MEMBER SRMS_Admin_User;
ALTER ROLE Instructor ADD MEMBER SRMS_Instructor_User;
ALTER ROLE TA ADD MEMBER SRMS_TA_User;
ALTER ROLE Student ADD MEMBER SRMS_Student_User;
ALTER ROLE GuestRole ADD MEMBER SRMS_Guest_User;
GO

/* Demo principals named after the demo application accounts; the EXECUTE AS
   smoke tests in the verification section use these. */
IF DATABASE_PRINCIPAL_ID(N'admin1') IS NULL CREATE USER admin1 WITHOUT LOGIN;
IF DATABASE_PRINCIPAL_ID(N'instructor1') IS NULL CREATE USER instructor1 WITHOUT LOGIN;
IF DATABASE_PRINCIPAL_ID(N'ta1') IS NULL CREATE USER ta1 WITHOUT LOGIN;
IF DATABASE_PRINCIPAL_ID(N'student1') IS NULL CREATE USER student1 WITHOUT LOGIN;
IF DATABASE_PRINCIPAL_ID(N'guest1') IS NULL CREATE USER guest1 WITHOUT LOGIN;
GO
ALTER ROLE Admin ADD MEMBER admin1;
ALTER ROLE Instructor ADD MEMBER instructor1;
ALTER ROLE TA ADD MEMBER ta1;
ALTER ROLE Student ADD MEMBER student1;
ALTER ROLE GuestRole ADD MEMBER guest1;
GO

/* 6. Restricted views */
CREATE VIEW dbo.vw_PublicCourses
AS SELECT CourseID,CourseName,PublicInfo FROM dbo.Course;
GO
CREATE OR ALTER VIEW dbo.vw_TA_Attendance
AS
SELECT A.AttendanceID, A.StudentID, S.FullName, A.CourseID,
       C.CourseName, A.Status, A.DateRecorded
FROM dbo.Attendance AS A
JOIN dbo.Student AS S ON S.StudentID = A.StudentID
JOIN dbo.Course AS C ON C.CourseID = A.CourseID
JOIN dbo.CourseAssignments AS CA ON CA.CourseID = A.CourseID
WHERE CA.TAUsername = USER_NAME();
GO
CREATE OR ALTER VIEW dbo.vw_StudentOwnProfile
AS
SELECT U.Username, S.StudentID, S.FullName, S.Email, S.DOB, S.Department
FROM dbo.Users AS U
JOIN dbo.Student AS S ON S.StudentID = U.StudentID
WHERE U.[Role] = N'Student'
  AND U.Username = USER_NAME();
GO
CREATE OR ALTER VIEW dbo.vw_CourseGradeStatistics
AS
SELECT G.CourseID, C.CourseName,
       COUNT(DISTINCT G.StudentID) AS StudentCount
FROM dbo.Grades AS G
JOIN dbo.Course AS C ON C.CourseID = G.CourseID
WHERE G.IsPublished = 1
GROUP BY G.CourseID, C.CourseName
HAVING COUNT(DISTINCT G.StudentID) >= 3;
GO
CREATE OR ALTER VIEW dbo.vw_StudentPublishedGrades
AS
SELECT PG.GradeID,PG.StudentID,PG.CourseID,C.CourseName,
       PG.PublishedValue_Encrypted,PG.ClassificationLevel,PG.PublishedAt
FROM dbo.PublishedGrades PG
JOIN dbo.Course C ON C.CourseID=PG.CourseID
JOIN dbo.Users U ON U.StudentID=PG.StudentID
WHERE U.Username=USER_NAME()
  AND U.[Role]=N'Student'
  AND PG.ClassificationLevel=1;
GO

/* 7. Stored procedures */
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

CREATE OR ALTER PROCEDURE dbo.usp_CheckMLSAccess
    @Username NVARCHAR(50),
    @DataClassification INT,
    @Operation NVARCHAR(10)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Clearance INT;
    SELECT @Clearance=ClearanceLevel
    FROM dbo.Users WHERE Username=@Username AND IsActive=1;
    IF @Clearance IS NULL THROW 52010,'MLS: unknown or inactive user.',1;
    IF NOT EXISTS(SELECT 1 FROM dbo.SecurityLevels WHERE LevelID=@DataClassification)
        THROW 52011,'MLS: invalid data classification.',1;

    IF UPPER(@Operation)=N'READ' AND @Clearance < @DataClassification
        THROW 52012,'MLS No Read Up: clearance is below the data classification.',1;
    IF UPPER(@Operation)=N'WRITE' AND @Clearance > @DataClassification
        THROW 52013,'MLS No Write Down: cannot write to a lower classification.',1;
    IF UPPER(@Operation) NOT IN (N'READ',N'WRITE')
        THROW 52014,'MLS operation must be READ or WRITE.',1;
    SELECT N'Allowed' AS MLS_Result,@Clearance AS UserClearance,@DataClassification AS DataClassification;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_GetPublicCourses
AS
BEGIN
    SET NOCOUNT ON;
    SELECT CourseID, CourseName, PublicInfo
    FROM dbo.vw_PublicCourses;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_GetOwnProfile
    @Username NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Role NVARCHAR(20), @Clearance INT, @StudentID INT;
    SELECT @Role=[Role], @Clearance=ClearanceLevel, @StudentID=StudentID
    FROM dbo.Users
    WHERE Username=@Username AND IsActive=1;

    IF @Role IS NULL THROW 53401, 'Unknown or inactive user.', 1;
    IF @Role NOT IN (N'Admin',N'Instructor',N'TA',N'Student')
        THROW 53402, 'This role cannot view a profile.', 1;
    IF @Clearance < 1
        THROW 53403, 'Confidential clearance is required to view a profile.', 1;

    SELECT @StudentID AS StudentID,
           P.FullName,
           P.Email,
           CASE WHEN P.Phone_Encrypted IS NULL THEN NULL ELSE N'[Encrypted]' END AS Phone,
           P.DOB,
           P.Department
    FROM dbo.UserProfiles P
    WHERE P.Username=@Username;
    IF @@ROWCOUNT=0 THROW 53404, 'Profile record was not found.', 1;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_UpdateOwnProfile
    @Username NVARCHAR(50),
    @FullName NVARCHAR(100),
    @Email NVARCHAR(100)=NULL,
    @Phone NVARCHAR(20)=NULL,
    @DOB DATE=NULL,
    @Department NVARCHAR(50)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Role NVARCHAR(20), @Clearance INT, @RowsUpdated INT;
    SELECT @Role=[Role], @Clearance=ClearanceLevel
    FROM dbo.Users WHERE Username=@Username AND IsActive=1;

    IF @Role IS NULL THROW 53610, 'Unknown or inactive user.', 1;
    IF @Role NOT IN (N'Admin',N'Instructor',N'TA')
        THROW 53611, 'Only Admin, Instructor, and TA can edit their own profile.', 1;
    IF @Clearance<1 THROW 53612, 'Confidential clearance is required.', 1;
    IF NULLIF(LTRIM(RTRIM(@FullName)),N'') IS NULL
        THROW 53613, 'Full name is required.', 1;
    IF @Phone IS NOT NULL AND LEN(@Phone)>20
        THROW 53614, 'Phone number is too long.', 1;

    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;
    UPDATE dbo.UserProfiles
       SET FullName=LTRIM(RTRIM(@FullName)),
           Email=NULLIF(LTRIM(RTRIM(@Email)),N''),
           Phone_Encrypted=CASE WHEN @Phone IS NULL OR LTRIM(RTRIM(@Phone))=N''
                 THEN Phone_Encrypted
                 ELSE EncryptByKey(Key_GUID(N'SRMS_AES_Key'),CONVERT(NVARCHAR(20),@Phone)) END,
           DOB=@DOB,
           Department=NULLIF(LTRIM(RTRIM(@Department)),N''),
           UpdatedAt=SYSDATETIME()
     WHERE Username=@Username;
    SET @RowsUpdated=@@ROWCOUNT;
    CLOSE SYMMETRIC KEY SRMS_AES_Key;

    IF @RowsUpdated=0 THROW 53615, 'Profile record was not found.', 1;

    IF @Role=N'Instructor'
        UPDATE I
           SET I.FullName=LTRIM(RTRIM(@FullName)),
               I.Email=NULLIF(LTRIM(RTRIM(@Email)),N'')
        FROM dbo.Instructor I
        JOIN dbo.Users U ON U.InstructorID=I.InstructorID
        WHERE U.Username=@Username;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_GetGrades
    @Username NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Role NVARCHAR(20), @Clearance INT, @StudentID INT;
    SELECT @Role=[Role], @Clearance=ClearanceLevel, @StudentID=StudentID
    FROM dbo.Users WHERE Username=@Username AND IsActive=1;

    IF @Role IS NULL THROW 53510, 'Unknown or inactive user.', 1;
    IF @Role NOT IN (N'Admin',N'Instructor',N'Student')
        THROW 53511, 'This role cannot view grades.', 1;

    IF @Role=N'Student'
    BEGIN
        IF @Clearance<1 THROW 53512, 'Confidential clearance is required.', 1;
        OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;
        SELECT P.GradeID,C.CourseName,
               TRY_CONVERT(DECIMAL(5,2),CONVERT(NVARCHAR(30),DecryptByKey(P.PublishedValue_Encrypted))) AS GradeValue,
               P.PublishedAt AS DatePublished
        FROM dbo.PublishedGrades P
        JOIN dbo.Course C ON C.CourseID=P.CourseID
        WHERE P.StudentID=@StudentID AND P.ClassificationLevel<=@Clearance;
        CLOSE SYMMETRIC KEY SRMS_AES_Key;
        RETURN;
    END;

    IF @Clearance<2 THROW 53513, 'Secret clearance is required.', 1;
    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;
    SELECT G.GradeID,S.FullName,C.CourseName,
           TRY_CONVERT(DECIMAL(5,2),CONVERT(NVARCHAR(30),DecryptByKey(G.GradeValue_Encrypted))) AS GradeValue,
           G.DateEntered,G.IsPublished
    FROM dbo.Grades G
    JOIN dbo.Student S ON S.StudentID=G.StudentID
    JOIN dbo.Course C ON C.CourseID=G.CourseID
    WHERE G.ClassificationLevel<=@Clearance
      AND (@Role=N'Admin' OR EXISTS
          (SELECT 1 FROM dbo.Users U
           JOIN dbo.CourseAssignments CA ON CA.InstructorID=U.InstructorID
           WHERE U.Username=@Username AND CA.CourseID=G.CourseID));
    CLOSE SYMMETRIC KEY SRMS_AES_Key;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_PublishGrade
    @Username NVARCHAR(50), @GradeID INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Role NVARCHAR(20),@Clearance INT,@StudentID INT,@CourseID INT,@EncryptedValue VARBINARY(MAX);
    SELECT @Role=[Role],@Clearance=ClearanceLevel
    FROM dbo.Users WHERE Username=@Username AND IsActive=1;
    IF @Role IS NULL THROW 53730, 'Unknown or inactive user.', 1;
    IF @Role NOT IN (N'Admin',N'Instructor') THROW 53731, 'Only Admin or Instructor can publish grades.', 1;
    IF @Clearance<>2 THROW 53732, 'Secret clearance is required.', 1;

    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;
    SELECT @StudentID=StudentID,@CourseID=CourseID,
           @EncryptedValue=EncryptByKey(Key_GUID(N'SRMS_AES_Key'),
               CONVERT(NVARCHAR(30),DecryptByKey(GradeValue_Encrypted)))
    FROM dbo.Grades
    WHERE GradeID=@GradeID AND IsPublished=1 AND ClassificationLevel=2;
    CLOSE SYMMETRIC KEY SRMS_AES_Key;
    IF @StudentID IS NULL THROW 53733, 'Grade not found or not published.', 1;
    IF @Role=N'Instructor' AND NOT EXISTS
       (SELECT 1 FROM dbo.Users U JOIN dbo.CourseAssignments CA ON CA.InstructorID=U.InstructorID
        WHERE U.Username=@Username AND CA.CourseID=@CourseID)
        THROW 53734, 'Instructor may publish only grades for assigned courses.', 1;

    IF EXISTS(SELECT 1 FROM dbo.PublishedGrades WHERE GradeID=@GradeID)
        UPDATE dbo.PublishedGrades
        SET PublishedValue_Encrypted=@EncryptedValue,PublishedAt=SYSDATETIME()
        WHERE GradeID=@GradeID;
    ELSE
        INSERT dbo.PublishedGrades(GradeID,StudentID,CourseID,PublishedValue_Encrypted)
        VALUES(@GradeID,@StudentID,@CourseID,@EncryptedValue);
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_AddGrade
    @Username NVARCHAR(50), @StudentID INT, @CourseID INT,
    @GradeValue DECIMAL(5,2), @IsPublished BIT=0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @Role NVARCHAR(20), @Clearance INT, @GradeID INT;
    SELECT @Role=[Role],@Clearance=ClearanceLevel
    FROM dbo.Users WHERE Username=@Username AND IsActive=1;
    IF @Role IS NULL THROW 53720, 'Unknown or inactive user.', 1;
    IF @Role NOT IN (N'Admin',N'Instructor') THROW 53721, 'Only Admin or Instructor can enter grades.', 1;
    IF @Clearance<>2 THROW 53722, 'Secret clearance is required.', 1;
    IF @GradeValue<0 OR @GradeValue>100 THROW 53723, 'Grade must be between 0 and 100.', 1;
    IF NOT EXISTS(SELECT 1 FROM dbo.Student WHERE StudentID=@StudentID)
        THROW 53724, 'Student does not exist.', 1;
    IF NOT EXISTS(SELECT 1 FROM dbo.Course WHERE CourseID=@CourseID)
        THROW 53725, 'Course does not exist.', 1;
    IF @Role=N'Instructor' AND NOT EXISTS
       (SELECT 1 FROM dbo.Users U JOIN dbo.CourseAssignments CA ON CA.InstructorID=U.InstructorID
        WHERE U.Username=@Username AND CA.CourseID=@CourseID)
        THROW 53726, 'Instructor may enter grades only for assigned courses.', 1;

    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;
    INSERT dbo.Grades(StudentID,StudentID_Encrypted,CourseID,GradeValue_Encrypted,
                      IsPublished,EnteredBy,ClassificationLevel)
    VALUES(@StudentID,EncryptByKey(Key_GUID(N'SRMS_AES_Key'),CONVERT(NVARCHAR(20),@StudentID)),
           @CourseID,EncryptByKey(Key_GUID(N'SRMS_AES_Key'),CONVERT(NVARCHAR(30),@GradeValue)),
           @IsPublished,@Username,2);
    SET @GradeID=CONVERT(INT,SCOPE_IDENTITY());
    CLOSE SYMMETRIC KEY SRMS_AES_Key;
    IF @IsPublished=1 EXEC dbo.usp_PublishGrade @Username=@Username,@GradeID=@GradeID;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_GetCourseAverage
    @Username NVARCHAR(50), @CourseID INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Role NVARCHAR(20),@Clearance INT,@N INT,@Avg DECIMAL(5,2);
    SELECT @Role=[Role],@Clearance=ClearanceLevel
    FROM dbo.Users WHERE Username=@Username AND IsActive=1;
    IF @Role IS NULL THROW 53740, 'Unknown or inactive user.', 1;
    IF @Role NOT IN (N'Admin',N'Instructor') THROW 53741, 'Only Admin or Instructor can request statistics.', 1;
    IF @Clearance<2 THROW 53742, 'Secret clearance is required.', 1;
    IF NOT EXISTS(SELECT 1 FROM dbo.Course WHERE CourseID=@CourseID)
        THROW 53743, 'Course does not exist.', 1;
    IF @Role=N'Instructor' AND NOT EXISTS
       (SELECT 1 FROM dbo.Users U JOIN dbo.CourseAssignments CA ON CA.InstructorID=U.InstructorID
        WHERE U.Username=@Username AND CA.CourseID=@CourseID)
        THROW 53744, 'Instructor may view statistics only for assigned courses.', 1;

    SELECT @N=COUNT(DISTINCT StudentID)
    FROM dbo.Grades WHERE CourseID=@CourseID AND IsPublished=1;
    IF @N<3 THROW 53745, 'Inference Control: minimum group size is 3 distinct students.', 1;

    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;
    SELECT @Avg=AVG(TRY_CONVERT(DECIMAL(5,2),CONVERT(NVARCHAR(30),DecryptByKey(GradeValue_Encrypted))))
    FROM dbo.Grades WHERE CourseID=@CourseID AND IsPublished=1;
    CLOSE SYMMETRIC KEY SRMS_AES_Key;
    SELECT @CourseID AS CourseID,@N AS StudentCount,@Avg AS AverageGrade;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_SetAttendance
    @Username NVARCHAR(50),
    @StudentID INT,
    @CourseID INT,
    @Status BIT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @Role NVARCHAR(20), @Clearance INT, @NewAttendanceID INT;
    SELECT @Role=[Role],@Clearance=ClearanceLevel
    FROM dbo.Users WHERE Username=@Username AND IsActive=1;

    IF @Role IS NULL THROW 53701, 'Unknown or inactive user.', 1;
    IF @Role NOT IN (N'Admin',N'Instructor',N'TA')
        THROW 53702, 'Role cannot manage attendance.', 1;
    IF @Clearance<>2
        THROW 53703, 'Secret clearance is required to manage attendance.', 1;
    IF NOT EXISTS(SELECT 1 FROM dbo.Student WHERE StudentID=@StudentID)
        THROW 53704, 'Student does not exist.', 1;
    IF NOT EXISTS(SELECT 1 FROM dbo.Course WHERE CourseID=@CourseID)
        THROW 53705, 'Course does not exist.', 1;
    IF @Role=N'TA' AND NOT EXISTS
       (SELECT 1 FROM dbo.CourseAssignments WHERE CourseID=@CourseID AND TAUsername=@Username)
        THROW 53706, 'TA may manage attendance only in assigned courses.', 1;
    IF @Role=N'Instructor' AND NOT EXISTS
       (SELECT 1 FROM dbo.Users U
        JOIN dbo.CourseAssignments CA ON CA.InstructorID=U.InstructorID
        WHERE U.Username=@Username AND CA.CourseID=@CourseID)
        THROW 53707, 'Instructor may manage attendance only in assigned courses.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;
        INSERT dbo.Attendance(StudentID,CourseID,Status,RecordedBy,ClassificationLevel)
        VALUES(@StudentID,@CourseID,@Status,@Username,2);
        SET @NewAttendanceID=CONVERT(INT,SCOPE_IDENTITY());

        INSERT dbo.StudentAttendanceRelease
            (AttendanceID,StudentID,CourseID,Status,DateRecorded,ClassificationLevel)
        SELECT AttendanceID,StudentID,CourseID,Status,DateRecorded,1
        FROM dbo.Attendance WHERE AttendanceID=@NewAttendanceID;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_GetAttendance @Username NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Role NVARCHAR(20),@StudentID INT,@Clearance INT;
    SELECT @Role=[Role],@StudentID=StudentID,@Clearance=ClearanceLevel
    FROM dbo.Users WHERE Username=@Username AND IsActive=1;
    IF @Role IS NULL THROW 52060,'Unknown user.',1;
    IF @Role=N'Student'
    BEGIN
        IF @Clearance<1 THROW 52061,'Confidential clearance is required.',1;
        SELECT R.AttendanceID,C.CourseName,R.Status,R.DateRecorded
        FROM dbo.StudentAttendanceRelease R JOIN dbo.Course C ON C.CourseID=R.CourseID
        WHERE R.StudentID=@StudentID AND R.ClassificationLevel <= @Clearance;
    END
    ELSE IF @Role=N'TA'
    BEGIN
        IF @Clearance<2 THROW 52062,'MLS No Read Up: Secret clearance is required.',1;
        SELECT A.AttendanceID,A.StudentID,S.FullName,C.CourseName,A.Status,A.DateRecorded
        FROM dbo.Attendance A JOIN dbo.Student S ON S.StudentID=A.StudentID
        JOIN dbo.Course C ON C.CourseID=A.CourseID
        JOIN dbo.CourseAssignments CA ON CA.CourseID=A.CourseID AND CA.TAUsername=@Username;
    END
    ELSE IF @Role IN (N'Admin',N'Instructor')
    BEGIN
        IF @Clearance<2 THROW 52063,'MLS No Read Up: Secret clearance is required.',1;
        SELECT A.AttendanceID,A.StudentID,S.FullName,C.CourseName,A.Status,A.DateRecorded
        FROM dbo.Attendance A JOIN dbo.Student S ON S.StudentID=A.StudentID
        JOIN dbo.Course C ON C.CourseID=A.CourseID
        WHERE @Role=N'Admin' OR EXISTS
          (SELECT 1 FROM dbo.Users U JOIN dbo.CourseAssignments CA ON CA.InstructorID=U.InstructorID
           WHERE U.Username=@Username AND CA.CourseID=A.CourseID);
    END
    ELSE THROW 52064,'Not authorized to view attendance.',1;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_CheckInformationFlow
    @Username NVARCHAR(50),@SourceLevel INT,@DestinationLevel INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Clearance INT;
    SELECT @Clearance=ClearanceLevel FROM dbo.Users
    WHERE Username=@Username AND IsActive=1;
    IF @Clearance IS NULL THROW 52070,'Unknown or inactive user.',1;
    IF NOT EXISTS(SELECT 1 FROM dbo.SecurityLevels WHERE LevelID=@SourceLevel)
       OR NOT EXISTS(SELECT 1 FROM dbo.SecurityLevels WHERE LevelID=@DestinationLevel)
       THROW 52071,'Invalid source or destination classification.',1;
    IF @Clearance < @SourceLevel THROW 52072,'Flow Control: user is not cleared for the source data.',1;
    IF @SourceLevel > @DestinationLevel
       THROW 52073,'Flow Control blocked: classified information cannot flow downward.',1;
    SELECT N'Allowed' AS FlowResult,@SourceLevel AS SourceLevel,@DestinationLevel AS DestinationLevel;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_SubmitRoleRequest
    @Username NVARCHAR(50),@RequestedRole NVARCHAR(20),@Reason NVARCHAR(500),@Comments NVARCHAR(500)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @CurrentRole NVARCHAR(20);
    SELECT @CurrentRole=[Role] FROM dbo.Users WHERE Username=@Username AND IsActive=1;
    IF @CurrentRole IS NULL THROW 51018,'Unknown user.',1;
    IF @CurrentRole NOT IN (N'Student',N'TA') THROW 51019,'Only Student or TA can request a role upgrade.',1;
    IF NOT ((@CurrentRole=N'Student' AND @RequestedRole=N'TA') OR (@CurrentRole=N'TA' AND @RequestedRole=N'Instructor'))
        THROW 51020,'Requested role is not a valid upgrade.',1;
    IF NULLIF(LTRIM(RTRIM(@Reason)),N'') IS NULL THROW 51021,'A reason is required.',1;
    IF EXISTS(SELECT 1 FROM dbo.RoleRequests WHERE Username=@Username AND [Status]=N'Pending')
        THROW 51022,'You already have a pending request.',1;
    INSERT dbo.RoleRequests(Username,CurrentRole,RequestedRole,Reason,Comments)
    VALUES(@Username,@CurrentRole,@RequestedRole,@Reason,@Comments);
    SELECT SCOPE_IDENTITY() AS RequestID,N'Pending' AS [Status];
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_GetPendingRoleRequests
    @AdminUsername NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS
       (SELECT 1 FROM dbo.Users
        WHERE Username=@AdminUsername AND [Role]=N'Admin' AND IsActive=1)
        THROW 53710, 'Only an active Admin can view pending requests.', 1;
    SELECT RequestID,Username,CurrentRole,RequestedRole,Reason,Comments,RequestDate,[Status]
    FROM dbo.RoleRequests
    WHERE [Status]=N'Pending'
    ORDER BY RequestDate;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_ReviewRoleRequest
    @AdminUsername NVARCHAR(50),
    @RequestID INT,
    @Decision NVARCHAR(10)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Username=@AdminUsername AND [Role]=N'Admin' AND IsActive=1)
        THROW 53301, 'Only an active Admin can review role requests.', 1;
    IF @Decision NOT IN (N'Approve',N'Deny')
        THROW 53302, 'Decision must be Approve or Deny.', 1;

    DECLARE @Username NVARCHAR(50), @RequestedRole NVARCHAR(20), @NewInstructorID INT;
    SELECT @Username=Username, @RequestedRole=RequestedRole
    FROM dbo.RoleRequests
    WHERE RequestID=@RequestID AND [Status]=N'Pending';
    IF @Username IS NULL THROW 53303, 'Pending request not found.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;
        IF @Decision=N'Approve'
        BEGIN
            IF @RequestedRole=N'Instructor'
            BEGIN
                SELECT @NewInstructorID=InstructorID
                FROM dbo.Users WITH (UPDLOCK,HOLDLOCK)
                WHERE Username=@Username;
                IF @NewInstructorID IS NULL
                BEGIN
                    SELECT @NewInstructorID=ISNULL(MAX(InstructorID),500)+1
                    FROM dbo.Instructor WITH (UPDLOCK,HOLDLOCK);
                    INSERT dbo.Instructor(InstructorID,FullName,Email,ClearanceLevel)
                    VALUES(@NewInstructorID,@Username,NULL,2);
                END;
            END;

            UPDATE dbo.Users
            SET [Role]=@RequestedRole,
                ClearanceLevel=CASE WHEN @RequestedRole=N'Instructor' THEN 2 ELSE 2 END,
                InstructorID=CASE WHEN @RequestedRole=N'Instructor' THEN @NewInstructorID ELSE InstructorID END
            WHERE Username=@Username;
            UPDATE dbo.RoleRequests
            SET [Status]=N'Approved', ReviewedBy=@AdminUsername, ReviewDate=SYSDATETIME()
            WHERE RequestID=@RequestID AND [Status]=N'Pending';
        END
        ELSE
        BEGIN
            UPDATE dbo.RoleRequests
            SET [Status]=N'Denied', ReviewedBy=@AdminUsername, ReviewDate=SYSDATETIME()
            WHERE RequestID=@RequestID AND [Status]=N'Pending';
        END;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    SELECT RequestID,[Status] FROM dbo.RoleRequests WHERE RequestID=@RequestID;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_GetOwnRoleRequests
    @Username NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS
    (
        SELECT 1 FROM dbo.Users
        WHERE Username=@Username AND IsActive=1
          AND [Role] IN (N'Student',N'TA')
    )
        THROW 54401, 'Only an active Student or TA can view their own role requests.', 1;

    SELECT RequestID,CurrentRole,RequestedRole,Reason,Comments,RequestDate,[Status],ReviewDate
    FROM dbo.RoleRequests
    WHERE Username=@Username
    ORDER BY RequestDate DESC,RequestID DESC;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_AdminListUsers
    @AdminUsername NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Username=@AdminUsername AND [Role]=N'Admin' AND IsActive=1)
        THROW 53101, 'Only an active Admin can manage users.', 1;
    SELECT Username, [Role], ClearanceLevel, StudentID, InstructorID, IsActive
    FROM dbo.Users
    ORDER BY Username;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_AdminCreateUser
    @AdminUsername NVARCHAR(50),
    @NewUsername NVARCHAR(50),
    @Password NVARCHAR(200),
    @NewRole NVARCHAR(20),
    @StudentID INT,
    @InstructorID INT,
    @FullName NVARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NOT EXISTS (
        SELECT 1 FROM dbo.Users
        WHERE Username=@AdminUsername AND [Role]=N'Admin' AND IsActive=1
    ) THROW 53601, 'Only an active Admin can create accounts.', 1;

    SET @NewUsername = NULLIF(LTRIM(RTRIM(@NewUsername)), N'');
    SET @FullName = NULLIF(LTRIM(RTRIM(@FullName)), N'');
    IF @NewUsername IS NULL OR @FullName IS NULL
        THROW 53602, 'Username and full name are required.', 1;
    IF LEN(@Password) < 8
        THROW 53603, 'Password must contain at least 8 characters.', 1;
    IF @NewRole NOT IN (N'Admin',N'Instructor',N'TA',N'Student',N'Guest')
        THROW 53604, 'Choose a valid account role.', 1;
    IF @NewRole=N'Student'
    BEGIN
        IF @StudentID IS NULL OR NOT EXISTS (SELECT 1 FROM dbo.Student WHERE StudentID=@StudentID)
            THROW 53605, 'Choose an existing Student ID.', 1;
        IF EXISTS (SELECT 1 FROM dbo.Users WHERE StudentID=@StudentID AND IsActive=1)
            THROW 53606, 'This Student ID is already linked to an active account.', 1;
        SET @InstructorID=NULL;
    END
    ELSE IF @NewRole=N'Instructor'
    BEGIN
        IF @InstructorID IS NULL OR NOT EXISTS (SELECT 1 FROM dbo.Instructor WHERE InstructorID=@InstructorID)
            THROW 53607, 'Choose an existing Instructor ID.', 1;
        IF EXISTS (SELECT 1 FROM dbo.Users WHERE InstructorID=@InstructorID AND IsActive=1)
            THROW 53608, 'This Instructor ID is already linked to an active account.', 1;
        SET @StudentID=NULL;
    END
    ELSE
    BEGIN
        SET @StudentID=NULL;
        SET @InstructorID=NULL;
    END;

    DECLARE @Salt VARBINARY(16)=CRYPT_GEN_RANDOM(16);
    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;
    BEGIN TRY
        BEGIN TRANSACTION;
        INSERT dbo.Users
            (Username, PasswordSalt, [Role], ClearanceLevel, StudentID, InstructorID,
             IsActive, Username_Encrypted, PasswordHash_Encrypted)
        VALUES
            (@NewUsername, @Salt, @NewRole,
             CASE WHEN @NewRole IN (N'Admin',N'Instructor',N'TA') THEN 2 WHEN @NewRole=N'Student' THEN 1 ELSE 0 END,
             @StudentID, @InstructorID, 1,
             EncryptByKey(Key_GUID(N'SRMS_AES_Key'), CONVERT(NVARCHAR(50),@NewUsername)),
             EncryptByKey(Key_GUID(N'SRMS_AES_Key'), HASHBYTES('SHA2_256', CONVERT(VARBINARY(MAX),@Password)+@Salt)));

        INSERT dbo.UserProfiles(Username, FullName)
        VALUES (@NewUsername, @FullName);
        COMMIT TRANSACTION;
        CLOSE SYMMETRIC KEY SRMS_AES_Key;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        IF EXISTS (SELECT 1 FROM sys.openkeys WHERE key_name=N'SRMS_AES_Key')
            CLOSE SYMMETRIC KEY SRMS_AES_Key;
        THROW;
    END CATCH;

    SELECT Username,[Role],ClearanceLevel,StudentID,InstructorID
    FROM dbo.Users WHERE Username=@NewUsername;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_AdminGetUserDetails
    @AdminUsername NVARCHAR(50),
    @TargetUsername NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Username=@AdminUsername AND [Role]=N'Admin' AND IsActive=1)
        THROW 54101, 'Only an active Admin can view account details.', 1;

    SELECT U.Username,COALESCE(P.FullName,U.Username) AS FullName,
           U.[Role],U.ClearanceLevel,U.StudentID,U.InstructorID,U.IsActive
    FROM dbo.Users AS U
    LEFT JOIN dbo.UserProfiles AS P ON P.Username=U.Username
    WHERE U.Username=@TargetUsername;
    IF @@ROWCOUNT=0 THROW 54102, 'Account was not found.', 1;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_AdminUpdateAccount
    @AdminUsername NVARCHAR(50),
    @TargetUsername NVARCHAR(50),
    @NewUsername NVARCHAR(50),
    @NewFullName NVARCHAR(100),
    @NewPassword NVARCHAR(200),
    @NewRole NVARCHAR(20),
    @StudentID INT,
    @InstructorID INT,
    @IsActive BIT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Username=@AdminUsername AND [Role]=N'Admin' AND IsActive=1)
        THROW 54103, 'Only an active Admin can edit accounts.', 1;

    SET @NewUsername=NULLIF(LTRIM(RTRIM(@NewUsername)),N'');
    SET @NewFullName=NULLIF(LTRIM(RTRIM(@NewFullName)),N'');
    IF @NewUsername IS NULL OR @NewFullName IS NULL
        THROW 54104, 'Username and full name are required.', 1;
    IF @NewRole NOT IN (N'Admin',N'Instructor',N'TA',N'Student',N'Guest')
        THROW 54105, 'Select a valid account role.', 1;
    IF @NewPassword IS NOT NULL AND LEN(@NewPassword)<8
        THROW 54106, 'New password must contain at least 8 characters.', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Username=@TargetUsername)
        THROW 54107, 'Account was not found.', 1;
    IF @NewUsername=@TargetUsername SET @NewUsername=@TargetUsername;
    IF @NewUsername<>@TargetUsername AND EXISTS (SELECT 1 FROM dbo.Users WHERE Username=@NewUsername)
        THROW 54108, 'That username is already in use.', 1;

    IF @NewRole=N'Student'
    BEGIN
        IF @StudentID IS NULL OR NOT EXISTS (SELECT 1 FROM dbo.Student WHERE StudentID=@StudentID)
            THROW 54109, 'Choose an existing Student ID.', 1;
        IF EXISTS (SELECT 1 FROM dbo.Users WHERE StudentID=@StudentID AND IsActive=1 AND Username<>@TargetUsername)
            THROW 54110, 'That Student ID is already linked to another active account.', 1;
        SET @InstructorID=NULL;
    END
    ELSE IF @NewRole=N'Instructor'
    BEGIN
        IF @InstructorID IS NULL OR NOT EXISTS (SELECT 1 FROM dbo.Instructor WHERE InstructorID=@InstructorID)
            THROW 54111, 'Choose an existing Instructor ID.', 1;
        IF EXISTS (SELECT 1 FROM dbo.Users WHERE InstructorID=@InstructorID AND IsActive=1 AND Username<>@TargetUsername)
            THROW 54112, 'That Instructor ID is already linked to another active account.', 1;
        SET @StudentID=NULL;
    END
    ELSE
    BEGIN
        SET @StudentID=NULL;
        SET @InstructorID=NULL;
    END;

    IF @TargetUsername=@AdminUsername AND (@NewRole<>N'Admin' OR @IsActive=0)
        THROW 54113, 'You cannot remove your own Admin access in this screen.', 1;
    IF EXISTS (SELECT 1 FROM dbo.Users WHERE Username=@TargetUsername AND [Role]=N'Admin' AND IsActive=1)
       AND (@NewRole<>N'Admin' OR @IsActive=0)
       AND NOT EXISTS (SELECT 1 FROM dbo.Users WHERE [Role]=N'Admin' AND IsActive=1 AND Username<>@TargetUsername)
        THROW 54114, 'Keep at least one active Admin account.', 1;

    DECLARE @OldSalt VARBINARY(16),@OldEncryptedHash VARBINARY(MAX),@NewSalt VARBINARY(16),@NewEncryptedHash VARBINARY(MAX);
    DECLARE @ClearanceLevel INT=CASE @NewRole WHEN N'Admin' THEN 2 WHEN N'Instructor' THEN 2 WHEN N'TA' THEN 2 WHEN N'Student' THEN 1 ELSE 0 END;
    SELECT @OldSalt=PasswordSalt,@OldEncryptedHash=PasswordHash_Encrypted
    FROM dbo.Users WHERE Username=@TargetUsername;

    BEGIN TRY
        BEGIN TRANSACTION;
        OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;

        SET @NewSalt=@OldSalt;
        SET @NewEncryptedHash=@OldEncryptedHash;
        IF @NewPassword IS NOT NULL
        BEGIN
            SET @NewSalt=CRYPT_GEN_RANDOM(16);
            SET @NewEncryptedHash=EncryptByKey(Key_GUID(N'SRMS_AES_Key'),
                HASHBYTES('SHA2_256',CONVERT(VARBINARY(MAX),@NewPassword)+@NewSalt));
        END;

        IF @NewUsername<>@TargetUsername
        BEGIN
            INSERT dbo.Users(Username,PasswordSalt,[Role],ClearanceLevel,StudentID,InstructorID,IsActive,Username_Encrypted,PasswordHash_Encrypted)
            VALUES(@NewUsername,@NewSalt,@NewRole,@ClearanceLevel,@StudentID,@InstructorID,@IsActive,
                   EncryptByKey(Key_GUID(N'SRMS_AES_Key'),CONVERT(NVARCHAR(50),@NewUsername)),@NewEncryptedHash);

            IF EXISTS (SELECT 1 FROM dbo.UserProfiles WHERE Username=@TargetUsername)
                INSERT dbo.UserProfiles(Username,FullName,Email,Phone_Encrypted,DOB,Department)
                SELECT @NewUsername,@NewFullName,Email,Phone_Encrypted,DOB,Department
                FROM dbo.UserProfiles WHERE Username=@TargetUsername;
            ELSE
                INSERT dbo.UserProfiles(Username,FullName) VALUES(@NewUsername,@NewFullName);

            UPDATE dbo.Users SET IsActive=0 WHERE Username=@TargetUsername;
        END
        ELSE
        BEGIN
            UPDATE dbo.Users
            SET [Role]=@NewRole,ClearanceLevel=@ClearanceLevel,StudentID=@StudentID,InstructorID=@InstructorID,
                IsActive=@IsActive,PasswordSalt=@NewSalt,PasswordHash_Encrypted=@NewEncryptedHash,
                Username_Encrypted=EncryptByKey(Key_GUID(N'SRMS_AES_Key'),CONVERT(NVARCHAR(50),@NewUsername))
            WHERE Username=@TargetUsername;

            UPDATE dbo.UserProfiles SET FullName=@NewFullName,UpdatedAt=SYSDATETIME()
            WHERE Username=@TargetUsername;
            IF @@ROWCOUNT=0
                INSERT dbo.UserProfiles(Username,FullName) VALUES(@TargetUsername,@NewFullName);
        END;

        IF @NewRole=N'TA' AND @NewUsername<>@TargetUsername
            UPDATE dbo.CourseAssignments SET TAUsername=@NewUsername WHERE TAUsername=@TargetUsername;
        ELSE IF @NewRole<>N'TA'
            UPDATE dbo.CourseAssignments SET TAUsername=NULL WHERE TAUsername=@TargetUsername;

        IF @NewRole=N'Student'
            UPDATE dbo.Student SET FullName=@NewFullName WHERE StudentID=@StudentID;
        IF @NewRole=N'Instructor'
            UPDATE dbo.Instructor SET FullName=@NewFullName WHERE InstructorID=@InstructorID;

        CLOSE SYMMETRIC KEY SRMS_AES_Key;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT>0 ROLLBACK TRANSACTION;
        IF EXISTS (SELECT 1 FROM sys.openkeys WHERE key_name=N'SRMS_AES_Key')
            CLOSE SYMMETRIC KEY SRMS_AES_Key;
        THROW;
    END CATCH;

    SELECT Username,[Role],ClearanceLevel,StudentID,InstructorID,IsActive
    FROM dbo.Users WHERE Username=@NewUsername;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_AdminUpdateUserRole
    @AdminUsername NVARCHAR(50),
    @TargetUsername NVARCHAR(50),
    @NewRole NVARCHAR(20)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Username=@AdminUsername AND [Role]=N'Admin' AND IsActive=1)
        THROW 53310, 'Only an active Admin can change user roles.', 1;
    IF @NewRole NOT IN (N'Admin',N'Instructor',N'TA',N'Student',N'Guest')
        THROW 53311, 'Invalid role.', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Username=@TargetUsername AND IsActive=1)
        THROW 53312, 'Target user does not exist or is inactive.', 1;

    DECLARE @NewInstructorID INT=NULL;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF @NewRole=N'Instructor'
        BEGIN
            SELECT @NewInstructorID=InstructorID
            FROM dbo.Users WITH (UPDLOCK,HOLDLOCK) WHERE Username=@TargetUsername;
            IF @NewInstructorID IS NULL
            BEGIN
                SELECT @NewInstructorID=ISNULL(MAX(InstructorID),500)+1
                FROM dbo.Instructor WITH (UPDLOCK,HOLDLOCK);
                INSERT dbo.Instructor(InstructorID,FullName,Email,ClearanceLevel)
                VALUES(@NewInstructorID,@TargetUsername,NULL,2);
            END;
        END;
        UPDATE dbo.Users
        SET [Role]=@NewRole,
            ClearanceLevel=CASE @NewRole WHEN N'Admin' THEN 2 WHEN N'Instructor' THEN 2
                WHEN N'TA' THEN 2 WHEN N'Student' THEN 1 ELSE 0 END,
            InstructorID=CASE WHEN @NewRole=N'Instructor' THEN @NewInstructorID ELSE InstructorID END
        WHERE Username=@TargetUsername;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
    SELECT Username,[Role],ClearanceLevel,InstructorID
    FROM dbo.Users WHERE Username=@TargetUsername;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_AdminDeleteUser
    @AdminUsername NVARCHAR(50),
    @TargetUsername NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NOT EXISTS
    (
        SELECT 1 FROM dbo.Users
        WHERE Username=@AdminUsername AND [Role]=N'Admin' AND IsActive=1
    )
        THROW 54201, 'Only an active Admin can delete accounts.', 1;
    IF @TargetUsername=@AdminUsername
        THROW 54202, 'You cannot delete your own signed-in account.', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Username=@TargetUsername)
        THROW 54203, 'The selected account does not exist.', 1;
    IF EXISTS
       (SELECT 1 FROM dbo.Users WHERE Username=@TargetUsername AND [Role]=N'Admin' AND IsActive=1)
       AND NOT EXISTS
       (SELECT 1 FROM dbo.Users WHERE [Role]=N'Admin' AND IsActive=1 AND Username<>@TargetUsername)
        THROW 54204, 'Keep at least one active Admin account.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;
        DELETE FROM dbo.RoleRequests WHERE Username=@TargetUsername;
        UPDATE dbo.CourseAssignments SET TAUsername=NULL WHERE TAUsername=@TargetUsername;
        DELETE FROM dbo.UserProfiles WHERE Username=@TargetUsername;
        DELETE FROM dbo.Users WHERE Username=@TargetUsername;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT>0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

/* 8. Role permissions on the views and procedures */
GRANT SELECT ON dbo.vw_PublicCourses TO GuestRole,Student,TA,Instructor,Admin;
GRANT SELECT ON dbo.vw_TA_Attendance TO TA,Instructor,Admin;
GRANT SELECT ON dbo.vw_StudentOwnProfile TO Student;
GRANT SELECT ON dbo.vw_StudentPublishedGrades TO Student;
GRANT SELECT ON dbo.vw_CourseGradeStatistics TO Admin,Instructor;
GO

/* REVOKE example on a safe permission. */
GRANT SELECT ON dbo.Course TO GuestRole;
REVOKE SELECT ON dbo.Course FROM GuestRole;
GO

/* Approved stored-procedure operations by role. */
GRANT EXECUTE ON dbo.usp_Login TO Admin,Instructor,TA,Student,GuestRole;
GRANT EXECUTE ON dbo.usp_GetPublicCourses TO Admin,Instructor,TA,Student,GuestRole;
GRANT EXECUTE ON dbo.usp_GetOwnProfile TO Admin,Instructor,TA,Student;
GRANT EXECUTE ON dbo.usp_UpdateOwnProfile TO Admin,Instructor,TA,Student;
GRANT EXECUTE ON dbo.usp_GetGrades TO Admin,Instructor,Student;
GRANT EXECUTE ON dbo.usp_PublishGrade TO Admin,Instructor;
GRANT EXECUTE ON dbo.usp_AddGrade TO Admin,Instructor;
GRANT EXECUTE ON dbo.usp_GetCourseAverage TO Admin,Instructor;
GRANT EXECUTE ON dbo.usp_SetAttendance TO Admin,Instructor,TA;
GRANT EXECUTE ON dbo.usp_GetAttendance TO Admin,Instructor,TA,Student;
GRANT EXECUTE ON dbo.usp_CheckMLSAccess TO Admin,Instructor,TA,Student,GuestRole;
GRANT EXECUTE ON dbo.usp_CheckInformationFlow TO Admin,Instructor,TA,Student,GuestRole;
GRANT EXECUTE ON dbo.usp_SubmitRoleRequest TO Student,TA;
GRANT EXECUTE ON dbo.usp_GetPendingRoleRequests TO Admin;
GRANT EXECUTE ON dbo.usp_ReviewRoleRequest TO Admin;
GRANT EXECUTE ON dbo.usp_GetOwnRoleRequests TO Student,TA;
GRANT EXECUTE ON dbo.usp_AdminListUsers TO Admin;
GRANT EXECUTE ON dbo.usp_AdminCreateUser TO Admin;
GRANT EXECUTE ON dbo.usp_AdminGetUserDetails TO Admin;
GRANT EXECUTE ON dbo.usp_AdminUpdateAccount TO Admin;
GRANT EXECUTE ON dbo.usp_AdminUpdateUserRole TO Admin;
GRANT EXECUTE ON dbo.usp_AdminDeleteUser TO Admin;
GO

/* 9. Demo data links and the Confidential release copies */
/* Link the seeded instructor application account to the actual Instructor row. */
UPDATE dbo.Users
SET InstructorID=501
WHERE Username=N'instructor1' AND InstructorID IS NULL;
GO
/* Ensure a TA assignment references a real application account. */
IF NOT EXISTS
(
    SELECT 1 FROM sys.foreign_keys
    WHERE name=N'FK_CourseAssignments_TAUser'
      AND parent_object_id=OBJECT_ID(N'dbo.CourseAssignments')
)
BEGIN
    ALTER TABLE dbo.CourseAssignments
    ADD CONSTRAINT FK_CourseAssignments_TAUser
        FOREIGN KEY(TAUsername) REFERENCES dbo.Users(Username);
END;
GO
/* Seed the student-only Confidential release copy for existing attendance rows. */
INSERT dbo.StudentAttendanceRelease(AttendanceID,StudentID,CourseID,Status,DateRecorded,ClassificationLevel)
SELECT A.AttendanceID,A.StudentID,A.CourseID,A.Status,A.DateRecorded,1
FROM dbo.Attendance A
WHERE NOT EXISTS(SELECT 1 FROM dbo.StudentAttendanceRelease R WHERE R.AttendanceID=A.AttendanceID);
GO
/* Populate the controlled release table for grades already marked published. */
DECLARE @GradeToPublish INT;
DECLARE publish_cursor CURSOR LOCAL FAST_FORWARD FOR
    SELECT G.GradeID FROM dbo.Grades G WHERE G.IsPublished=1
      AND NOT EXISTS(SELECT 1 FROM dbo.PublishedGrades P WHERE P.GradeID=G.GradeID);
OPEN publish_cursor;
FETCH NEXT FROM publish_cursor INTO @GradeToPublish;
WHILE @@FETCH_STATUS=0
BEGIN
    EXEC dbo.usp_PublishGrade @Username=N'instructor1',@GradeID=@GradeToPublish;
    FETCH NEXT FROM publish_cursor INTO @GradeToPublish;
END;
CLOSE publish_cursor;
DEALLOCATE publish_cursor;
GO

/* 10. Team test accounts and their sample data.
       Six logins, all using <TEAM_PASSWORD>. Run once, after the installer has completed. */
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'dbo.Users',N'U') IS NULL
   OR OBJECT_ID(N'dbo.Student',N'U') IS NULL
   OR OBJECT_ID(N'dbo.Instructor',N'U') IS NULL
   OR OBJECT_ID(N'dbo.CourseAssignments',N'U') IS NULL
   OR OBJECT_ID(N'dbo.UserProfiles',N'U') IS NULL
BEGIN
    THROW 54001, 'SRMS_DB is missing required project tables. Confirm the installer completed.', 1;
END;
IF COL_LENGTH(N'dbo.Users',N'PasswordHash_Encrypted') IS NULL
   OR COL_LENGTH(N'dbo.Users',N'Username_Encrypted') IS NULL
BEGIN
    THROW 54002, 'The encrypted login columns are missing. Confirm the final security setup completed.', 1;
END;
IF EXISTS (SELECT 1 FROM dbo.Users WHERE Username IN
    (N'mohamed_essam',N'mohamed_hussein',N'mariam_mohamed',N'abdullah_hamada',N'abdulaziz_ahmed',N'basant_saleh'))
BEGIN
    THROW 54003, 'At least one team username already exists. This setup is designed to run once.', 1;
END;
IF (SELECT COUNT(*) FROM dbo.Course WHERE CourseID IN (1,2)) < 2
BEGIN
    THROW 54004, 'The two sample courses are missing. Confirm the project sample data exists.', 1;
END;

DECLARE @Student1ID INT, @Student2ID INT, @InstructorID INT;
DECLARE @DemoPassword NVARCHAR(200)=N'<TEAM_PASSWORD>';
DECLARE @TAUsername NVARCHAR(50)=N'mariam_mohamed';
DECLARE @InstructorUsername NVARCHAR(50)=N'mohamed_hussein';
DECLARE @Accounts TABLE
(
    Username NVARCHAR(50) NOT NULL,
    FullName NVARCHAR(100) NOT NULL,
    [Role] NVARCHAR(20) NOT NULL,
    ClearanceLevel INT NOT NULL,
    StudentID INT NULL,
    InstructorID INT NULL,
    PasswordSalt VARBINARY(16) NOT NULL
);

BEGIN TRY
    BEGIN TRANSACTION;

    SELECT @Student1ID=ISNULL(MAX(StudentID),1000)+1
    FROM dbo.Student WITH (UPDLOCK,HOLDLOCK);
    SET @Student2ID=@Student1ID+1;
    SELECT @InstructorID=ISNULL(MAX(InstructorID),500)+1
    FROM dbo.Instructor WITH (UPDLOCK,HOLDLOCK);

    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Certificate;

    INSERT dbo.Student
        (StudentID,StudentID_Encrypted,FullName,Email,Phone_Encrypted,DOB,Department,ClearanceLevel)
    VALUES
        (@Student1ID,EncryptByKey(Key_GUID(N'SRMS_AES_Key'),CONVERT(NVARCHAR(20),@Student1ID)),N'عبدالله حمادة',NULL,NULL,NULL,N'Database Security',1),
        (@Student2ID,EncryptByKey(Key_GUID(N'SRMS_AES_Key'),CONVERT(NVARCHAR(20),@Student2ID)),N'عبدالعزيز أحمد',NULL,NULL,NULL,N'Database Security',1);

    INSERT dbo.Instructor(InstructorID,FullName,Email,ClearanceLevel)
    VALUES (@InstructorID,N'محمد حسين',NULL,2);

    INSERT @Accounts(Username,FullName,[Role],ClearanceLevel,StudentID,InstructorID,PasswordSalt)
    VALUES
        (N'mohamed_essam',N'محمد عصام',N'Admin',2,NULL,NULL,CRYPT_GEN_RANDOM(16)),
        (@InstructorUsername,N'محمد حسين',N'Instructor',2,NULL,@InstructorID,CRYPT_GEN_RANDOM(16)),
        (@TAUsername,N'مريم محمد',N'TA',2,NULL,NULL,CRYPT_GEN_RANDOM(16)),
        (N'abdullah_hamada',N'عبدالله حمادة',N'Student',1,@Student1ID,NULL,CRYPT_GEN_RANDOM(16)),
        (N'abdulaziz_ahmed',N'عبدالعزيز أحمد',N'Student',1,@Student2ID,NULL,CRYPT_GEN_RANDOM(16)),
        (N'basant_saleh',N'بسنت صالح',N'Guest',0,NULL,NULL,CRYPT_GEN_RANDOM(16));

    INSERT dbo.Users
        (Username,PasswordSalt,[Role],ClearanceLevel,StudentID,InstructorID,IsActive,Username_Encrypted,PasswordHash_Encrypted)
    SELECT Username,PasswordSalt,[Role],ClearanceLevel,StudentID,InstructorID,1,
           EncryptByKey(Key_GUID(N'SRMS_AES_Key'),CONVERT(NVARCHAR(50),Username)),
           EncryptByKey(Key_GUID(N'SRMS_AES_Key'),HASHBYTES('SHA2_256',CONVERT(VARBINARY(MAX),@DemoPassword)+PasswordSalt))
    FROM @Accounts;

    INSERT dbo.UserProfiles(Username,FullName)
    SELECT Username,FullName FROM @Accounts;

    INSERT dbo.CourseAssignments(CourseID,InstructorID,TAUsername)
    SELECT C.CourseID,@InstructorID,@TAUsername
    FROM dbo.Course AS C
    WHERE C.CourseID IN (1,2)
      AND NOT EXISTS
          (SELECT 1 FROM dbo.CourseAssignments AS CA
           WHERE CA.CourseID=C.CourseID AND CA.InstructorID=@InstructorID);

    INSERT dbo.Grades
        (StudentID,StudentID_Encrypted,CourseID,GradeValue_Encrypted,IsPublished,ClassificationLevel,EnteredBy)
    VALUES
        (@Student1ID,EncryptByKey(Key_GUID(N'SRMS_AES_Key'),CONVERT(NVARCHAR(20),@Student1ID)),1,
         EncryptByKey(Key_GUID(N'SRMS_AES_Key'),CONVERT(NVARCHAR(20),N'88.50')),1,2,@InstructorUsername),
        (@Student2ID,EncryptByKey(Key_GUID(N'SRMS_AES_Key'),CONVERT(NVARCHAR(20),@Student2ID)),1,
         EncryptByKey(Key_GUID(N'SRMS_AES_Key'),CONVERT(NVARCHAR(20),N'76.00')),1,2,@InstructorUsername);

    INSERT dbo.Attendance(StudentID,CourseID,Status,ClassificationLevel,RecordedBy)
    VALUES
        (@Student1ID,1,1,2,@TAUsername),
        (@Student1ID,2,1,2,@TAUsername),
        (@Student2ID,1,0,2,@TAUsername),
        (@Student2ID,2,1,2,@TAUsername);

    /* Turn off the old demonstration accounts without deleting their records. */
    UPDATE dbo.Users
    SET IsActive=0
    WHERE Username IN (N'admin1',N'instructor1',N'ta1',N'student1',N'guest1',N'Mariam');

    CLOSE SYMMETRIC KEY SRMS_AES_Key;
    COMMIT TRANSACTION;

    SELECT U.Username,U.[Role],U.ClearanceLevel,U.StudentID,U.InstructorID,U.IsActive
    FROM dbo.Users AS U
    WHERE U.Username IN
        (N'mohamed_essam',N'mohamed_hussein',N'mariam_mohamed',N'abdullah_hamada',N'abdulaziz_ahmed',N'basant_saleh')
    ORDER BY CASE U.[Role] WHEN N'Admin' THEN 1 WHEN N'Instructor' THEN 2 WHEN N'TA' THEN 3 WHEN N'Student' THEN 4 ELSE 5 END,
             U.Username;
    PRINT N'Team test accounts created. Shared test password: <TEAM_PASSWORD>';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT>0 ROLLBACK TRANSACTION;
    IF EXISTS (SELECT 1 FROM sys.openkeys WHERE key_name=N'SRMS_AES_Key')
        CLOSE SYMMETRIC KEY SRMS_AES_Key;
    THROW;
END CATCH;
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
/* Login test: all demo users use <DEMO_PASSWORD>. */
-- EXEC dbo.usp_Login N'instructor1',N'<DEMO_PASSWORD>';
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
