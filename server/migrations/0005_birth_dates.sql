-- A child's whole date of birth (YYYY-MM-DD), when their parent gives it. birth_year stays, filled in from it, for
-- older versions of the apps that only know the year.
ALTER TABLE children ADD COLUMN birth_date TEXT;
