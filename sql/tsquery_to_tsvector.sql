/*
Function: TSQUERY_TO_TSVECTOR

Accepts: 
- config      REGCONFIG - PGSQL Text Search Language Configuration
- input_query TSQuery - a well-formed TSQuery that is may be complex, containing 
  logical and phrase/distance operators

Returns a TABLE where each row contains:
- phrase_vector as a TSVector representation of a phrase
- phrase_query as a TSQuery representation of a phrase pattern

In effect, this function considers a TSQuery to contain a list of phrase queries 
separated by brackets and logical operators.

Though negated terms are removed from the resulting table, other logical operators 
and brackets are ignored, and the table is then a representation of a list of 
phrase patterns in the query
*/

CREATE OR REPLACE FUNCTION TSQUERY_TO_TSVECTOR(config REGCONFIG, input_query TSQUERY)
RETURNS TABLE(phrase_vector TSVECTOR, phrase_query TSQUERY) AS
$$
DECLARE
    input_text TEXT;
BEGIN
    -- Remove Negated query terms and replace <-> with the equivalent <1> distance term
    input_text := replace(querytree(input_query)::TEXT, '<->', '<1>');
    -- Strip Brackets
    input_text := regexp_replace(input_text, '\(|\)', '', 'g');

    RETURN QUERY 
    -- ts_filter + setweight is used to remove both dummy lexemes and extra lexemes
    -- produced by Hunspell dictionaries (which can generate multiple lexemes for a
    -- single word, e.g. 'enfant' -> 'enfant','enfer'). We keep only lexemes that 
    -- were originally present in the query phrase.
    -- Set everything to weight D, set query lexemes to A, filter for A, remove weights
    (SELECT setweight(ts_filter(setweight(setweight(phrase_vec, 'D'), 
                                          'A',
                                          query_lexemes), 
                                '{a}'), 
                      'D') AS phrase_vector, 
            split_query AS phrase_query
     -- REPLACE_MULTIPLE_STRINGS will replace each of the <n> strings with n dummy word  entries
     FROM (SELECT to_tsvector(config,
                              (SELECT REPLACE_MULTIPLE_STRINGS(split_query, 
                                                               array_agg('<' || g[1] || '>'), 
                                                               array_agg(REPEAT(' xdummywordx ', g[1]::SMALLINT - 1)))
                               -- regexp for all of the <n> terms in a phrase segment
                               FROM regexp_matches(split_query, '<(\d+)>', 'g') AS matches(g))) as phrase_vec,
                  split_query::TSQUERY,
                  -- Extract the original query lexemes from the split_query text
                  ARRAY(SELECT m[1] FROM regexp_matches(split_query, '''(\w+)''', 'g') AS m) as query_lexemes
           -- Splits Query as Text into a collection of phrases delimiter by AND/OR symbols
           FROM (SELECT regexp_split_to_table(input_text, '\&|\|') AS split_query) AS terms) AS termvec);
END;
$$
STABLE
LANGUAGE plpgsql;

-- OVERLOAD Arity-2 form, to infer the default_text_search_config for parsing
CREATE OR REPLACE FUNCTION TSQUERY_TO_TSVECTOR(input_query TSQUERY)
RETURNS TABLE(phrase_vector TSVECTOR, phrase_query TSQUERY) AS
$$
BEGIN
   RETURN QUERY 
   (SELECT * FROM TSQUERY_TO_TSVECTOR(current_setting('default_text_search_config')::REGCONFIG, input_query));
END;
$$
STABLE
LANGUAGE plpgsql;