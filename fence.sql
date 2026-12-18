BEGIN;
SET LOCAL lock_timeout = '5s';
LOCK TABLE public.items IN ACCESS EXCLUSIVE MODE;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.items FROM app_writer;
INSERT INTO public.items (label) VALUES ('cutover-marker');
COMMIT;
