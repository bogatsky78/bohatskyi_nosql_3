// 0. Індекси (unique constraints) — створюються до завантаження будь-яких даних
CREATE CONSTRAINT user_id IF NOT EXISTS
FOR (u:User) REQUIRE u.userId IS UNIQUE;

CREATE CONSTRAINT movie_id IF NOT EXISTS
FOR (m:Movie) REQUIRE m.movieId IS UNIQUE;

CREATE CONSTRAINT genre_name IF NOT EXISTS
FOR (g:Genre) REQUIRE g.name IS UNIQUE;

CREATE INDEX movie_year IF NOT EXISTS
FOR (m:Movie) ON (m.year);

CREATE INDEX rated_rating IF NOT EXISTS
FOR ()-[r:RATED]-() ON (r.rating);

CALL db.awaitIndexes(300);

// 1. Користувачі
LOAD CSV WITH HEADERS FROM 'file:///users.csv' AS row
MERGE (u:User {userId: toInteger(row.userId)})
SET u.gender = row.gender,
    u.age = toInteger(row.age),
    u.occupation = toInteger(row.occupation);

// 2. Фільми
LOAD CSV WITH HEADERS FROM 'file:///movies.csv' AS row
MERGE (m:Movie {movieId: toInteger(row.movieId)})
SET m.title = row.title,
    m.year = toInteger(row.year);

// 3. Жанри та зв'язки HAS_GENRE
LOAD CSV WITH HEADERS FROM 'file:///movies.csv' AS row
WITH toInteger(row.movieId) AS movieId, split(row.genres, '|') AS genres
MATCH (m:Movie {movieId: movieId})
UNWIND genres AS genreName
MERGE (g:Genre {name: genreName})
MERGE (m)-[:HAS_GENRE]->(g);

// 4. Оцінки (ребра RATED) батчами
CALL apoc.periodic.iterate(
  "LOAD CSV WITH HEADERS FROM 'file:///ratings.csv' AS row RETURN row",
  "MATCH (u:User {userId: toInteger(row.userId)})
   MATCH (m:Movie {movieId: toInteger(row.movieId)})
   MERGE (u)-[r:RATED]->(m)
   SET r.rating = toInteger(row.rating),
       r.timestamp = toInteger(row.timestamp)",
  {batchSize: 10000, parallel: false}
)
YIELD batches, total, timeTaken, committedOperations, failedOperations, errorMessages
RETURN batches, total, timeTaken, committedOperations, failedOperations, errorMessages;

// 5. Перевірка
MATCH (u:User) RETURN count(u) AS users;
MATCH (m:Movie) RETURN count(m) AS movies;
MATCH (g:Genre) RETURN count(g) AS genres;
MATCH ()-[r:RATED]->() RETURN count(r) AS ratings;
MATCH ()-[h:HAS_GENRE]->() RETURN count(h) AS has_genre;

// 6. Перевірка на дублікати
MATCH (u:User) WITH u.userId AS id, count(*) AS c WHERE c > 1 RETURN count(id) AS duplicate_users;
MATCH (m:Movie) WITH m.movieId AS id, count(*) AS c WHERE c > 1 RETURN count(id) AS duplicate_movies;
MATCH (u:User)-[r:RATED]->(m:Movie)
WITH u, m, count(r) AS c WHERE c > 1
RETURN count(*) AS duplicate_ratings;
