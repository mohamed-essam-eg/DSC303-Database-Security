-- Part 2 of 6 - Restricted views and flow control: the five views, usp_GetPublicCourses, usp_CheckInformationFlow. Author: Mohamed Essam
-- Course sections: 4.2 Inference Control; 4.3 Flow Control; 4.1 role-based view grants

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

CREATE OR ALTER PROCEDURE dbo.usp_GetPublicCourses
AS
BEGIN
    SET NOCOUNT ON;
    SELECT CourseID, CourseName, PublicInfo
    FROM dbo.vw_PublicCourses;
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

/* 8. Role permissions on the views and procedures */
GRANT SELECT ON dbo.vw_PublicCourses TO GuestRole,Student,TA,Instructor,Admin;
GRANT SELECT ON dbo.vw_TA_Attendance TO TA,Instructor,Admin;
GRANT SELECT ON dbo.vw_StudentOwnProfile TO Student;
GRANT SELECT ON dbo.vw_StudentPublishedGrades TO Student;
GRANT SELECT ON dbo.vw_CourseGradeStatistics TO Admin,Instructor;
GO
