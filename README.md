# SRMS — Secure Student Records Management System

A SQL Server database with a Python desktop client that enforces role-based access, multilevel security and inference control over student records.

**▶ Live demo: [srms-database-security.vercel.app/login](https://srms-database-security.vercel.app/login)**

Sign in with any demo account — the password for all of them is `Demo@2026`:

| Role | Username | What it can see |
| --- | --- | --- |
| Instructor | `instructor1` | Grades and course statistics |
| TA | `ta1` | Attendance for assigned courses |
| Student | `student1` | Own profile, grades and attendance |
| Guest | `guest1` | Public course information only |

The web demo is a Flask + SQLite port of the same rules; the SQL Server project below is the original.

## Features

- **Role-based access control** — five database roles (Admin, Instructor, TA, Student, Guest). Every operation runs through a stored procedure that checks the caller's role before it touches any data.
- **Restricted views** — the base tables are denied to every role, so a direct `SELECT` fails with error 229. Each role reads only the rows its views expose, and the views filter on `USER_NAME()`.
- **Multilevel security (Bell-LaPadula)** — every account carries a clearance level, and `usp_CheckMLSAccess` enforces no read up and no write down.
- **Inference control** — `usp_GetCourseAverage` and `vw_CourseGradeStatistics` refuse to answer for any group smaller than three students.
- **Encryption at rest** — a database master key, a certificate and an AES-256 symmetric key encrypt the phone, student-ID, grade and login columns with `ENCRYPTBYKEY`.
- **Procedure-only data access** — the client never sends raw SQL, so the security checks live in the database and cannot be bypassed from the interface.

## Tech stack

- **Microsoft SQL Server (T-SQL)** — schema, database roles and `DENY` permissions, five restricted views, 22 stored procedures, and a DMK → certificate → AES-256 encryption hierarchy.
- **Python 3 desktop client** — Tkinter + pyodbc, one screen per stored procedure.
- **Live web demo** — Flask + SQLite on Vercel, the same rules behind a browser UI.

## Repository layout

```
DSC303-Database-Security/
  install/00_install_full.sql          the whole install in one script
  parts/01_encryption.sql              Abdullah Hamada
  parts/02_views.sql                   Mohamed Essam
  parts/03_permissions_accounts.sql    Mohamed Hussein
  parts/04_schema_mls.sql              Abdelaziz Ahmed
  parts/05_grades_attendance.sql       Basant Saleh
  parts/06_users_requests.sql          Mariam Mohamed
  app/SRMS_GUI_DBS.py                  the desktop client (Tkinter + pyodbc)
  app/requirements.txt
  docs/SRMS_Documentation_Report.pdf   the project documentation
```

`install/00_install_full.sql` is the whole script in one file. The files under `parts/` are excerpts of it, kept in the script's own order and split by author. Run the installer, not the parts.

The `<...>` placeholders in these files stand for the passwords and values set during the install. The real passwords stay on your own machine and are typed when you run the script.

## Run the desktop version

1. Install the ODBC driver: **ODBC Driver 17 for SQL Server** (or 18).
2. Install the Python dependency: `pip install -r app/requirements.txt`.
3. Run `install/00_install_full.sql` once, in SSMS, as a sysadmin login.
4. Point the connection settings at the top of `app/SRMS_GUI_DBS.py` at your own SQL Server instance, then start the client:

```
python app/SRMS_GUI_DBS.py
```

The installer runs top to bottom in its own order: the encryption hierarchy, the schema and classification values, sample records, the encrypted and MLS columns, the database roles with their `DENY` permissions, the restricted views, the stored procedures, the role permissions on those views and procedures, the demo data links, the six team accounts, and finally the verification queries.

## Where each requirement is met

| Requirement | Where |
| --- | --- |
| Access Control | `parts/03_permissions_accounts.sql` — database roles, GRANT and DENY, account procedures |
| Inference Control | `parts/05_grades_attendance.sql` — `usp_GetCourseAverage` refuses any group smaller than 3 students |
| Flow Control | `parts/02_views.sql` — the restricted views and `usp_CheckInformationFlow` |
| Multilevel Security | `parts/04_schema_mls.sql` — classification columns, `usp_CheckMLSAccess`, clearance profiles |
| Encryption | `parts/01_encryption.sql` — DMK, certificate, AES-256 key, encrypted login columns, `usp_Login` |
| GUI Application | `app/SRMS_GUI_DBS.py` |
| Documentation | `docs/SRMS_Documentation_Report.pdf` |
| Role upgrade request | `parts/06_users_requests.sql` — `usp_SubmitRoleRequest`, `usp_GetOwnRoleRequests` |
| Admin dashboard shows pending requests | `parts/06_users_requests.sql` — `usp_GetPendingRoleRequests`, `usp_ReviewRoleRequest` |

## Parts

| # | Person | Part | File |
| --- | --- | --- | --- |
| 1 | Abdullah Hamada | Encryption at rest: key hierarchy, encrypted columns, `usp_Login`, verification queries | `parts/01_encryption.sql` |
| 2 | Mohamed Essam | Restricted views and flow control: the five views, `usp_GetPublicCourses`, `usp_CheckInformationFlow` | `parts/02_views.sql` |
| 3 | Mohamed Hussein | Roles, permissions and account management: roles, DENY, GRANT, account procedures, team accounts | `parts/03_permissions_accounts.sql` |
| 4 | Abdelaziz Ahmed | Schema and multilevel security: tables, sample records, classification columns, `usp_CheckMLSAccess`, profiles | `parts/04_schema_mls.sql` |
| 5 | Basant Saleh | Grades, attendance and inference control: grade, average and attendance procedures | `parts/05_grades_attendance.sql` |
| 6 | Mariam Mohamed | Users, role requests and Confidential release copies | `parts/06_users_requests.sql` |

## Contributing

Branch with your name, change only your own file under `parts/` and your own row in the table above, then open a pull request.
