-- Part 3 of 6 - Roles, permissions and account management. Author: Mohamed Hussein
-- Course sections: 4.1 Access Control (RBAC) and its security matrix; 3.6 USERS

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

/* 10. Team test accounts and their sample data.
       Six logins, all using <team password>. Run once, after the installer has completed. */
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
DECLARE @DemoPassword NVARCHAR(200)=N'<team password>';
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
    PRINT N'Team test accounts created. Shared test password: <team password>';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT>0 ROLLBACK TRANSACTION;
    IF EXISTS (SELECT 1 FROM sys.openkeys WHERE key_name=N'SRMS_AES_Key')
        CLOSE SYMMETRIC KEY SRMS_AES_Key;
    THROW;
END CATCH;
GO
