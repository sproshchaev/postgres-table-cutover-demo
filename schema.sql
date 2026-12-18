CREATE ROLE app_writer LOGIN;

CREATE TABLE public.items (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    label text NOT NULL UNIQUE
);

GRANT SELECT ON public.items TO app_writer;
