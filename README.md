# SRMS - Secure Student Records Management System

A SQL Server database for a student records system, built for the Database Security term project (Phase 2).
It implements role-based access control, restricted views, multilevel security with Bell-LaPadula, inference control and encryption at rest.
Every operation runs through a stored procedure that checks the caller's role and clearance before it touches any data.

## What is in this repository

This repository holds one part of the project, the project report and the bonus GUI. The other five parts are kept by their owners: each teammate adds their own file under `parts/` in their own branch and opens a pull request.

| # | Part | Owner | File |
|---|------|-------|------|
| 1 | Encryption at rest: key hierarchy, encrypted columns, `usp_Login`, verification queries | Mohamed Hussein | `parts/01_encryption.sql` |
| 2 | Restricted views and flow control: the five views, `usp_GetPublicCourses`, `usp_CheckInformationFlow` | Mohamed Essam | `parts/02_views.sql` |
| 3 | Roles, permissions and account management: roles, DENY, GRANT, account procedures, team accounts | Abdullah Hamada | `parts/03_permissions_accounts.sql` |
| 4 | Schema and multilevel security: tables, sample records, classification columns, `usp_CheckMLSAccess`, profiles | Abdelaziz Ahmed | `parts/04_schema_mls.sql` |
| 5 | Grades, attendance and inference control: grade, average and attendance procedures | Basant Saleh | `parts/05_grades_attendance.sql` |
| 6 | Users, role requests and Confidential release copies | Mariam Mohamed | `parts/06_users_requests.sql` |

The files under `parts/` are excerpts of one install script, kept in the script's own order.

## My part

`parts/02_views.sql` holds the restricted views and the information-flow procedures: the five views that expose only the columns each role may see, `usp_GetPublicCourses`, and `usp_CheckInformationFlow`, which stops a query from returning data at a higher classification than the caller's clearance.

## Bonus: the GUI

`gui/SRMS_GUI.py` is the bonus interface for the SQL project: a desktop app that connects to `SRMS_DB` and calls the stored procedures, so the same role and clearance checks apply as when the script is used directly.

To run it you need Python 3, `pyodbc`, a Microsoft ODBC Driver for SQL Server, and a connection to the `SRMS_DB` database. Set the server name at the top of the file, then run `python gui/SRMS_GUI.py`.

The database work it calls lives in the SQL part: the tables, roles, views and procedures that the GUI depends on are created by that script, so the GUI is only the interface on top of it.

## Report

`SRMS_Documentation_Report.pdf` is the project documentation report: the schema, roles, procedures and the five security models, in SQL Server.

## Contributing

Branch with your name, add only your own file under `parts/`, and open a pull request. Do not edit anyone else's file.
