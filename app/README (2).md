# SRMS desktop application

`SRMS_GUI_DBS.py` is the Tkinter client for the SRMS database.

## Run

1. Install the ODBC driver: **ODBC Driver 17 for SQL Server** (or 18).
2. Install the Python dependency:

   ```
   pip install -r requirements.txt
   ```

3. Run the installer first, once, in SSMS: `install/00_install_full.sql`.
4. Start the app:

   ```
   python SRMS_GUI_DBS.py
   ```

The connection settings are at the top of the file. Point them at your own SQL Server instance and log in with one of the accounts the installer creates.

Every screen calls a stored procedure; the app never sends raw SQL. So the role and clearance checks happen inside the database, not in the interface.
