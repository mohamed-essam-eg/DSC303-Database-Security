# SRMS - Secure Student Records Management System

A SQL Server database with a desktop client, built for the Database Security term project (Phase 2).

It implements role-based access control, restricted views, multilevel security with Bell-LaPadula, inference control and encryption at rest. Every operation runs through a stored procedure that checks the caller's role and clearance before it touches any data.

## Repository layout

```
DSC303-Database-Security/
  README.md
  install/00_install_full.sql          the whole install, 1572 lines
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

`install/00_install_full.sql` is the whole script in one file. The files under `parts/` are excerpts of it, kept in the script's own order and split by author. **Run the installer, not the parts.**

The `<...>` placeholders in these files stand for the passwords and values set during the install. The real passwords stay on your own machine and are typed when you run the script.

## Install

Run `install/00_install_full.sql` once, as a sysadmin login, on the target SQL Server instance. It runs top to bottom in its own order:

1. encryption hierarchy: DMK, certificate, AES-256 symmetric key
2. classification values and the project schema
3. sample records
4. encrypted login columns and MLS classification columns
5. database roles, DENY permissions and the role principals
6. restricted views
7. stored procedures
8. role permissions on the views and procedures
9. demo data links and the Confidential release copies
10. the six team accounts
11. verification queries, then removal of the demo logins

## Run the application

See [app/README.md](app/README.md). In short: install ODBC Driver 17, `pip install -r app/requirements.txt`, then `python app/SRMS_GUI_DBS.py`.

The client talks only to stored procedures, so the security checks live in the database rather than in the interface.

## Where each requirement is met

| Requirement | Where |
|---|---|
| Access Control | `parts/03_permissions_accounts.sql` - database roles, GRANT and DENY, account procedures |
| Inference Control | `parts/05_grades_attendance.sql` - `usp_GetCourseAverage` refuses any group smaller than 3 students |
| Flow Control | `parts/02_views.sql` - the restricted views and `usp_CheckInformationFlow` |
| Multilevel Security | `parts/04_schema_mls.sql` - classification columns, `usp_CheckMLSAccess`, clearance profiles |
| Encryption | `parts/01_encryption.sql` - DMK, certificate, AES-256 key, encrypted login columns, `usp_Login` |
| GUI Application | `app/SRMS_GUI_DBS.py` |
| Documentation | `docs/SRMS_Documentation_Report.pdf` |
| Role upgrade request | `parts/06_users_requests.sql` - `usp_SubmitRoleRequest`, `usp_GetOwnRoleRequests` |
| Admin dashboard shows pending requests | `parts/06_users_requests.sql` - `usp_GetPendingRoleRequests`, `usp_ReviewRoleRequest` |

## Parts

| # | Person | Part | File | Lines |
|---|--------|------|------|-------|
| 1 | Abdullah Hamada | Encryption at rest: key hierarchy, encrypted columns, `usp_Login`, verification queries | `parts/01_encryption.sql` | 162 |
| 2 | Mohamed Essam | Restricted views and flow control: the five views, `usp_GetPublicCourses`, `usp_CheckInformationFlow` | `parts/02_views.sql` | 82 |
| 3 | Mohamed Hussein | Roles, permissions and account management: roles, DENY, GRANT, account procedures, team accounts | `parts/03_permissions_accounts.sql` | 325 |
| 4 | Abdelaziz Ahmed | Schema and multilevel security: tables, sample records, classification columns, `usp_CheckMLSAccess`, profiles | `parts/04_schema_mls.sql` | 355 |
| 5 | Basant Saleh | Grades, attendance and inference control: grade, average and attendance procedures | `parts/05_grades_attendance.sql` | 233 |
| 6 | Mariam Mohamed | Users, role requests and Confidential release copies | `parts/06_users_requests.sql` | 382 |

## Contributing

Branch with your name, change only your own file under `parts/` and your own row in the table above, then open a pull request.
