-- Part 4 of 6 - Schema and multilevel security: tables, sample records, classification columns, usp_CheckMLSAccess, profiles. Author: Abdelaziz Ahmed
-- Course sections: 3 Required Database Schema; 4.4 Multilevel Security (Bell-LaPadula)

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
      Demo password for every demo account: <demo password> */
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
VALUES (N'admin1',HASHBYTES('SHA2_256',CONVERT(VARBINARY(MAX),N'<demo password>')+@Salt),@Salt,N'Admin',3);
SET @Salt = CRYPT_GEN_RANDOM(16);
INSERT dbo.Users(Username,PasswordHash,PasswordSalt,[Role],ClearanceLevel)
VALUES (N'instructor1',HASHBYTES('SHA2_256',CONVERT(VARBINARY(MAX),N'<demo password>')+@Salt),@Salt,N'Instructor',2);
SET @Salt = CRYPT_GEN_RANDOM(16);
INSERT dbo.Users(Username,PasswordHash,PasswordSalt,[Role],ClearanceLevel)
VALUES (N'ta1',HASHBYTES('SHA2_256',CONVERT(VARBINARY(MAX),N'<demo password>')+@Salt),@Salt,N'TA',1);
SET @Salt = CRYPT_GEN_RANDOM(16);
INSERT dbo.Users(Username,PasswordHash,PasswordSalt,[Role],ClearanceLevel,StudentID)
VALUES (N'student1',HASHBYTES('SHA2_256',CONVERT(VARBINARY(MAX),N'<demo password>')+@Salt),@Salt,N'Student',1,1001);
SET @Salt = CRYPT_GEN_RANDOM(16);
INSERT dbo.Users(Username,PasswordHash,PasswordSalt,[Role],ClearanceLevel)
VALUES (N'guest1',HASHBYTES('SHA2_256',CONVERT(VARBINARY(MAX),N'<demo password>')+@Salt),@Salt,N'Guest',0);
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
