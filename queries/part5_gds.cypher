// ============================================================
// 5.1. PageRank на графі фільмів
// ============================================================

// Крок 1: матеріалізуємо ребра фільм-фільм через спільних користувачів
MATCH (m1:Movie)<-[r1:RATED]-(u:User)-[r2:RATED]->(m2:Movie)
WHERE r1.rating >= 4 AND r2.rating >= 4 AND id(m1) < id(m2)
WITH m1, m2, count(u) AS weight
WHERE size([(m1)<-[:RATED]-() | 1]) > 20
  AND size([(m2)<-[:RATED]-() | 1]) > 20
WITH m1, m2, weight
ORDER BY weight DESC
LIMIT 50000
MERGE (m1)-[co:CO_RATED]-(m2)
SET co.weight = weight;

// Крок 2: створюємо проєкцію на основі матеріалізованих ребер
CALL gds.graph.project(
  'movieGraph',
  'Movie',
  { CO_RATED: { orientation: 'UNDIRECTED', properties: 'weight' } }
)
YIELD graphName, nodeCount, relationshipCount;

// Крок 3а: зважений PageRank, топ-15 фільмів поруч із кількістю оцінок і ступенем у CO_RATED
CALL gds.pageRank.stream('movieGraph', {
  relationshipWeightProperty: 'weight',
  dampingFactor: 0.85,
  maxIterations: 100
})
YIELD nodeId, score
WITH gds.util.asNode(nodeId) AS m, score
WHERE COUNT { (m)-[:CO_RATED]-() } > 0
RETURN m.title AS title, m.year AS year,
       round(score, 3) AS pageRank,
       COUNT { (m)<-[:RATED]-() } AS numRatings,
       COUNT { (m)-[:CO_RATED]-() } AS coRatedDegree
ORDER BY pageRank DESC
LIMIT 15;

// Крок 3б: зберігаємо PageRank у властивість вузла для подальшого аналізу й візуалізації
CALL gds.pageRank.write('movieGraph', {
  relationshipWeightProperty: 'weight',
  dampingFactor: 0.85,
  maxIterations: 100,
  writeProperty: 'pageRank'
})
YIELD nodePropertiesWritten, ranIterations, didConverge;

// Крок 3в: ранг за PageRank проти рангу за кількістю оцінок серед фільмів графа CO_RATED
MATCH (m:Movie) WHERE COUNT { (m)-[:CO_RATED]-() } > 0
WITH m, COUNT { (m)<-[:RATED]-() } AS numRatings
ORDER BY numRatings DESC
WITH collect(m) AS byPopularity
UNWIND range(0, size(byPopularity) - 1) AS popRank
WITH byPopularity[popRank] AS m, popRank + 1 AS popularityRank
ORDER BY m.pageRank DESC
WITH collect({m: m, popularityRank: popularityRank}) AS rows
UNWIND range(0, size(rows) - 1) AS i
WITH rows[i].m AS m, i + 1 AS pageRankRank, rows[i].popularityRank AS popularityRank,
     size(rows) AS graphMovies
WITH m, pageRankRank, popularityRank, popularityRank - pageRankRank AS rankGain, graphMovies
ORDER BY rankGain DESC
WITH graphMovies, collect({m: m, pr: pageRankRank, pop: popularityRank, gain: rankGain}) AS ranked
UNWIND ranked[0..8] + ranked[-8..] AS row
WITH graphMovies, row.m AS m, row.pr AS pageRankRank, row.pop AS popularityRank, row.gain AS rankGain
MATCH (m)<-[r:RATED]-(:User)
RETURN graphMovies, m.title AS title, pageRankRank, popularityRank, rankGain,
       round(avg(r.rating), 2) AS avgRating
ORDER BY rankGain DESC;

// Крок 3г: розподіл жанрів серед 50 фільмів з найвищим PageRank
MATCH (m:Movie) WHERE m.pageRank IS NOT NULL
WITH m ORDER BY m.pageRank DESC LIMIT 50
MATCH (m)-[:HAS_GENRE]->(g:Genre)
RETURN g.name AS genre, count(*) AS movies
ORDER BY movies DESC;

// Крок 3д (для візуалізації в Neo4j Browser): топ-15 фільмів за PageRank і найсильніші ребра між ними
MATCH (m:Movie) WHERE m.pageRank IS NOT NULL
WITH m ORDER BY m.pageRank DESC LIMIT 15
WITH collect(m) AS top
UNWIND top AS a
MATCH (a)-[co:CO_RATED]->(b) WHERE b IN top AND co.weight >= 1280
RETURN a, co, b;

// Крок 4: видаляємо проєкцію та тимчасові ребра
CALL gds.graph.drop('movieGraph');
MATCH ()-[co:CO_RATED]-() DELETE co;
MATCH (m:Movie) REMOVE m.pageRank;


// ============================================================
// 5.2. Виявлення спільнот (Louvain)
// ============================================================

// Крок 1: матеріалізуємо ребра користувач-користувач через спільні фільми
MATCH (u1:User)-[r1:RATED]->(m:Movie)<-[r2:RATED]-(u2:User)
WHERE r1.rating >= 4 AND r2.rating >= 4 AND id(u1) < id(u2)
WITH u1, u2, count(m) AS weight
WITH u1, u2, weight
ORDER BY weight DESC
LIMIT 50000
MERGE (u1)-[sim:SIMILAR]-(u2)
SET sim.weight = weight;

// Крок 2: створюємо проєкцію
CALL gds.graph.project(
  'userSimilarity',
  'User',
  { SIMILAR: { orientation: 'UNDIRECTED', properties: 'weight' } }
)
YIELD graphName, nodeCount, relationshipCount;

// Крок 3а: скільки користувачів реально мають ребра SIMILAR (решта ізольовані)
MATCH (u:User)
RETURN sum(CASE WHEN COUNT { (u)-[:SIMILAR]-() } > 0 THEN 1 ELSE 0 END) AS connectedUsers,
       sum(CASE WHEN COUNT { (u)-[:SIMILAR]-() } = 0 THEN 1 ELSE 0 END) AS isolatedUsers;

// Крок 3б: зважений Louvain, запис ідентифікатора спільноти у вузол
CALL gds.louvain.write('userSimilarity', {
  relationshipWeightProperty: 'weight',
  writeProperty: 'community',
  concurrency: 1
})
YIELD communityCount, modularity, ranLevels, modularities;

// Крок 3в: 10 найбільших спільнот (лише користувачі з ребрами SIMILAR)
MATCH (u:User) WHERE COUNT { (u)-[:SIMILAR]-() } > 0
WITH u.community AS community, count(*) AS size,
     round(avg(u.age), 1) AS avgAgeCode,
     round(100.0 * sum(CASE WHEN u.gender = 'F' THEN 1 ELSE 0 END) / count(*), 1) AS pctFemale,
     round(avg(COUNT { (u)-[:RATED]->() }), 0) AS avgRatings
RETURN community, size, avgAgeCode, pctFemale, avgRatings
ORDER BY size DESC
LIMIT 10;

// Крок 4а: топ-3 жанри для кожної з 10 найбільших спільнот (за фільмами з оцінками 4–5)
MATCH (u:User) WHERE COUNT { (u)-[:SIMILAR]-() } > 0
WITH u.community AS community, count(*) AS size
ORDER BY size DESC LIMIT 10
MATCH (u:User {community: community})-[r:RATED]->(:Movie)-[:HAS_GENRE]->(g:Genre)
WHERE r.rating >= 4
WITH community, size, g.name AS genre, count(*) AS likes
ORDER BY community, likes DESC
WITH community, size, collect({genre: genre, likes: likes}) AS genres,
     sum(likes) AS total
RETURN community, size,
       [x IN genres[0..3] | x.genre + ' ' + toString(round(100.0 * x.likes / total, 1)) + '%'] AS top3Genres
ORDER BY size DESC;

// Крок 4б: жанри, які спільнота любить помітно більше за всіх (lift = частка в спільноті / частка в усіх)
MATCH (:User)-[r:RATED]->(:Movie)-[:HAS_GENRE]->(g:Genre)
WHERE r.rating >= 4
WITH g.name AS genre, count(*) AS likes
WITH collect({genre: genre, likes: likes}) AS globalRows, sum(likes) AS globalTotal
UNWIND globalRows AS gr
WITH gr.genre AS genre, 1.0 * gr.likes / globalTotal AS globalShare
WITH collect({genre: genre, share: globalShare}) AS globalShares
MATCH (u:User) WHERE COUNT { (u)-[:SIMILAR]-() } > 0
WITH globalShares, u.community AS community, count(*) AS size
ORDER BY size DESC LIMIT 10
MATCH (u:User {community: community})-[r:RATED]->(:Movie)-[:HAS_GENRE]->(g:Genre)
WHERE r.rating >= 4
WITH globalShares, community, size, g.name AS genre, count(*) AS likes
WITH globalShares, community, size, collect({genre: genre, likes: likes}) AS rows, sum(likes) AS total
UNWIND rows AS row
WITH community, size, row.genre AS genre,
     (1.0 * row.likes / total) / [s IN globalShares WHERE s.genre = row.genre][0].share AS lift
ORDER BY community, lift DESC
WITH community, size, collect(genre + ' x' + toString(round(lift, 2))) AS byLift
RETURN community, size, byLift[0..3] AS overRepresented, byLift[-2..] AS underRepresented
ORDER BY size DESC;

// Крок 4в: «фірмові» фільми спільнот — ті, що спільнота любить набагато частіше за всіх
MATCH (u:User) WHERE COUNT { (u)-[:SIMILAR]-() } > 0
WITH u.community AS community, count(*) AS size
ORDER BY size DESC LIMIT 10
MATCH (u:User {community: community})-[r:RATED]->(m:Movie)
WHERE r.rating >= 4
WITH community, size, m, count(*) AS likes,
     COUNT { (m)<-[r2:RATED]-() WHERE r2.rating >= 4 } AS globalLikes
WITH community, size, m, (1.0 * likes / size) / (1.0 * globalLikes / 6040) AS lift
WHERE likes >= 0.2 * size
WITH community, size, m, lift ORDER BY community, lift DESC
WITH community, size, collect(m.title)[0..4] AS signatureMovies
RETURN community, size, signatureMovies
ORDER BY size DESC;

// ------------------------------------------------------------
// 5.2б. Louvain на графі схожості Jaccard (topK = 10 для кожного користувача)
// ------------------------------------------------------------

// Крок 4г: двочастковий граф User → Movie лише з оцінками 4–5
MATCH (u:User)-[r:RATED]->(m:Movie)
WHERE r.rating >= 4
WITH gds.graph.project('likes', u, m, {
  sourceNodeLabels: labels(u),
  targetNodeLabels: labels(m)
}) AS g
RETURN g.graphName AS graphName, g.nodeCount AS nodeCount, g.relationshipCount AS relationshipCount;

// Крок 4д: для кожного користувача 10 найсхожіших за Jaccard (у пам'яті GDS, без запису в базу)
CALL gds.nodeSimilarity.mutate('likes', {
  topK: 10,
  mutateRelationshipType: 'SIMILAR_JACCARD',
  mutateProperty: 'score'
})
YIELD nodesCompared, relationshipsWritten, similarityDistribution
RETURN nodesCompared, relationshipsWritten,
       round(similarityDistribution.p50, 3) AS medianJaccard,
       round(similarityDistribution.max, 3) AS maxJaccard;

// Крок 4е: Louvain на ребрах SIMILAR_JACCARD
CALL gds.louvain.write('likes', {
  nodeLabels: ['User'],
  relationshipTypes: ['SIMILAR_JACCARD'],
  relationshipWeightProperty: 'score',
  writeProperty: 'tasteCommunity',
  concurrency: 1
})
YIELD communityCount, modularity, ranLevels
RETURN communityCount, round(modularity, 4) AS modularity, ranLevels;

// Крок 4є: 10 найбільших спільнот, демографія і жанри з найбільшим та найменшим lift
MATCH (:User)-[r:RATED]->(:Movie)-[:HAS_GENRE]->(g:Genre)
WHERE r.rating >= 4
WITH g.name AS genre, count(*) AS likes
WITH collect({genre: genre, likes: likes}) AS globalRows, sum(likes) AS globalTotal
UNWIND globalRows AS gr
WITH collect({genre: gr.genre, share: 1.0 * gr.likes / globalTotal}) AS globalShares
MATCH (u:User) WHERE u.tasteCommunity IS NOT NULL
WITH globalShares, u.tasteCommunity AS community, count(*) AS size,
     round(avg(u.age), 1) AS avgAgeCode,
     round(100.0 * sum(CASE WHEN u.gender = 'F' THEN 1 ELSE 0 END) / count(*), 1) AS pctFemale
ORDER BY size DESC LIMIT 10
MATCH (u:User {tasteCommunity: community})-[r:RATED]->(:Movie)-[:HAS_GENRE]->(g:Genre)
WHERE r.rating >= 4
WITH globalShares, community, size, avgAgeCode, pctFemale, g.name AS genre, count(*) AS likes
WITH globalShares, community, size, avgAgeCode, pctFemale,
     collect({genre: genre, likes: likes}) AS rows, sum(likes) AS total
UNWIND rows AS row
WITH community, size, avgAgeCode, pctFemale, row.genre AS genre, row.likes AS likes, total,
     (1.0 * row.likes / total) / [s IN globalShares WHERE s.genre = row.genre][0].share AS lift
ORDER BY community, likes DESC
WITH community, size, avgAgeCode, pctFemale, total,
     collect({genre: genre, likes: likes, lift: lift}) AS rows
WITH community, size, avgAgeCode, pctFemale,
     [x IN rows[0..3] | x.genre + ' ' + toString(round(100.0 * x.likes / total, 1)) + '%'] AS top3Genres,
     rows
UNWIND rows AS x
WITH community, size, avgAgeCode, pctFemale, top3Genres, x ORDER BY x.lift DESC
WITH community, size, avgAgeCode, pctFemale, top3Genres,
     collect(x.genre + ' x' + toString(round(x.lift, 2))) AS byLift
RETURN community, size, avgAgeCode, pctFemale, top3Genres,
       byLift[0..3] AS overRepresented, byLift[-2..] AS underRepresented
ORDER BY size DESC;

// Крок 4ж: «фірмові» фільми 10 найбільших спільнот
MATCH (u:User) WHERE u.tasteCommunity IS NOT NULL
WITH u.tasteCommunity AS community, count(*) AS size
ORDER BY size DESC LIMIT 10
MATCH (u:User {tasteCommunity: community})-[r:RATED]->(m:Movie)
WHERE r.rating >= 4
WITH community, size, m, count(*) AS likes,
     COUNT { (m)<-[r2:RATED]-() WHERE r2.rating >= 4 } AS globalLikes
WITH community, size, m, (1.0 * likes / size) / (1.0 * globalLikes / 6040) AS lift
WHERE likes >= 0.2 * size
WITH community, size, m, lift ORDER BY community, lift DESC
WITH community, size, collect(m.title)[0..4] AS signatureMovies
RETURN community, size, signatureMovies
ORDER BY size DESC;

// Крок 4з (для візуалізації): записуємо ребра SIMILAR_JACCARD у базу
// і позначаємо 4 найбільші спільноти тимчасовими лейблами C1..C4
CALL gds.graph.relationship.write('likes', 'SIMILAR_JACCARD', 'score')
YIELD relationshipsWritten
RETURN relationshipsWritten;

MATCH (u:User) WHERE u.tasteCommunity IS NOT NULL
WITH u.tasteCommunity AS community, count(*) AS size
ORDER BY size DESC LIMIT 4
WITH collect(community) AS top
UNWIND range(0, 3) AS i
MATCH (u:User {tasteCommunity: top[i]})
CALL apoc.create.addLabels(u, ['C' + toString(i + 1)]) YIELD node
RETURN 'C' + toString(i + 1) AS label, count(node) AS users;

// Крок 4и (для візуалізації): по 12 найзв'язніших користувачів з кожної з 4 спільнот і ребра між ними
UNWIND ['C1', 'C2', 'C3', 'C4'] AS label
MATCH (u:User) WHERE label IN labels(u)
WITH label, u, COUNT { (u)-[:SIMILAR_JACCARD]-(v) WHERE label IN labels(v) } AS inside
ORDER BY label, inside DESC
WITH label, collect(u)[0..12] AS sample
WITH collect(sample) AS samples
WITH reduce(acc = [], s IN samples | acc + s) AS nodes
UNWIND nodes AS a
MATCH (a)-[s:SIMILAR_JACCARD]->(b) WHERE b IN nodes
RETURN a, s, b;

// Крок 5: видаляємо проєкції, тимчасові ребра, властивості й лейбли
CALL gds.graph.drop('userSimilarity');
CALL gds.graph.drop('likes');
MATCH ()-[sim:SIMILAR]-() DELETE sim;
MATCH ()-[sj:SIMILAR_JACCARD]-() DELETE sj;
MATCH (u:User) REMOVE u.community, u.tasteCommunity, u:C1:C2:C3:C4;


// ============================================================
// 5.3. Найкоротший шлях між користувачами (Dijkstra)
// ============================================================

// Проєкція потрібна та сама, що і для Louvain — пересотворіть, якщо видалили
MATCH (u1:User)-[r1:RATED]->(m:Movie)<-[r2:RATED]-(u2:User)
WHERE r1.rating >= 4 AND r2.rating >= 4 AND id(u1) < id(u2)
WITH u1, u2, count(m) AS weight
WITH u1, u2, weight
ORDER BY weight DESC
LIMIT 50000
MERGE (u1)-[sim:SIMILAR]-(u2)
SET sim.weight = weight;

// Вартість ребра: чим більше спільних улюблених фільмів, тим «коротше» ребро
MATCH ()-[sim:SIMILAR]->()
SET sim.cost = 1.0 / sim.weight;

CALL gds.graph.project(
  'userGraph',
  'User',
  { SIMILAR: { orientation: 'UNDIRECTED', properties: ['weight', 'cost'] } }
)
YIELD graphName, nodeCount, relationshipCount;

// Крок 1: компоненти зв'язності — між якими користувачами шлях узагалі існує
CALL gds.wcc.stream('userGraph')
YIELD nodeId, componentId
WITH componentId, count(*) AS size
WHERE size > 1
RETURN componentId, size
ORDER BY size DESC
LIMIT 5;

// Крок 2: Dijkstra без ваг (кількість хопів) для кількох пар користувачів з графа SIMILAR
MATCH (u:User) WHERE COUNT { (u)-[:SIMILAR]-() } > 0
WITH u ORDER BY COUNT { (u)-[:SIMILAR]-() } ASC, u.userId
WITH collect(u) AS sparse
MATCH (u:User) WHERE COUNT { (u)-[:SIMILAR]-() } > 0
WITH sparse, u ORDER BY COUNT { (u)-[:SIMILAR]-() } DESC
WITH sparse, collect(u) AS dense
UNWIND [[dense[0], dense[1]], [dense[0], sparse[0]], [sparse[0], sparse[1]],
        [sparse[2], sparse[3]], [sparse[4], sparse[-1]], [dense[5], sparse[10]]] AS pair
WITH pair[0] AS source, pair[1] AS target
CALL gds.shortestPath.dijkstra.stream('userGraph', {
  sourceNode: source,
  targetNode: target
})
YIELD totalCost, nodeIds
RETURN source.userId AS fromUser, target.userId AS toUser,
       toInteger(totalCost) AS hops, size(nodeIds) - 2 AS intermediateUsers,
       [n IN gds.util.asNodes(nodeIds) | n.userId] AS path;

// Крок 3: зважений Dijkstra (cost = 1/weight) для тієї ж пари sparse[0] → sparse[1]
MATCH (u:User) WHERE COUNT { (u)-[:SIMILAR]-() } > 0
WITH u ORDER BY COUNT { (u)-[:SIMILAR]-() } ASC, u.userId
WITH collect(u) AS sparse
WITH sparse[0] AS source, sparse[1] AS target
CALL gds.shortestPath.dijkstra.stream('userGraph', {
  sourceNode: source,
  targetNode: target,
  relationshipWeightProperty: 'cost'
})
YIELD totalCost, nodeIds, costs
RETURN source.userId AS fromUser, target.userId AS toUser,
       size(nodeIds) - 1 AS hops, round(totalCost, 4) AS totalCost,
       [n IN gds.util.asNodes(nodeIds) | n.userId] AS path;

// Крок 4: середня довжина шляху — Dijkstra від 20 рівномірно взятих джерел до всіх досяжних користувачів
MATCH (u:User) WHERE COUNT { (u)-[:SIMILAR]-() } > 0
WITH u ORDER BY u.userId
WITH collect(u) AS us
UNWIND range(0, 19) AS i
WITH us[i * (size(us) / 20)] AS u
CALL gds.allShortestPaths.dijkstra.stream('userGraph', { sourceNode: u })
YIELD targetNode, totalCost
WHERE targetNode <> id(u)
RETURN count(*) AS paths,
       round(avg(totalCost), 2) AS avgHops,
       percentileDisc(totalCost, 0.5) AS medianHops,
       percentileDisc(totalCost, 0.9) AS p90Hops,
       max(totalCost) AS maxHops;

// Крок 4б: розподіл довжин шляхів для тієї ж процедури
MATCH (u:User) WHERE COUNT { (u)-[:SIMILAR]-() } > 0
WITH u ORDER BY u.userId
WITH collect(u) AS us
UNWIND range(0, 19) AS i
WITH us[i * (size(us) / 20)] AS u
CALL gds.allShortestPaths.dijkstra.stream('userGraph', { sourceNode: u })
YIELD targetNode, totalCost
WHERE targetNode <> id(u)
RETURN toInteger(totalCost) AS hops, count(*) AS paths
ORDER BY hops;

// Крок 5: для порівняння — ті самі метрики на графі Jaccard topK=10 (як у 5.2б), де немає хабів
MATCH (u:User)-[r:RATED]->(m:Movie)
WHERE r.rating >= 4
WITH gds.graph.project('likesPaths', u, m, {
  sourceNodeLabels: labels(u),
  targetNodeLabels: labels(m)
}) AS g
RETURN g.graphName AS graphName;

CALL gds.nodeSimilarity.mutate('likesPaths', {
  topK: 10,
  mutateRelationshipType: 'SIMILAR_JACCARD',
  mutateProperty: 'score'
})
YIELD relationshipsWritten
RETURN relationshipsWritten;

CALL gds.graph.relationships.toUndirected('likesPaths', {
  relationshipType: 'SIMILAR_JACCARD',
  mutateRelationshipType: 'SIMILAR_JACCARD_U'
})
YIELD relationshipsWritten
RETURN relationshipsWritten;

CALL gds.wcc.stats('likesPaths', {
  nodeLabels: ['User'],
  relationshipTypes: ['SIMILAR_JACCARD_U']
})
YIELD componentCount, componentDistribution
RETURN componentCount, componentDistribution.max AS largestComponent;

MATCH (u:User) WHERE COUNT { (u)-[r:RATED]->() WHERE r.rating >= 4 } > 0
WITH u ORDER BY u.userId
WITH collect(u) AS us
UNWIND range(0, 19) AS i
WITH us[i * (size(us) / 20)] AS u
CALL gds.allShortestPaths.dijkstra.stream('likesPaths', {
  sourceNode: u,
  nodeLabels: ['User'],
  relationshipTypes: ['SIMILAR_JACCARD_U']
})
YIELD targetNode, totalCost
WHERE targetNode <> id(u)
WITH toInteger(totalCost) AS hops
WITH collect(hops) AS hopList
UNWIND hopList AS hops
WITH hopList, hops, count(*) AS paths
ORDER BY hops
RETURN size(hopList) AS totalPaths,
       round(reduce(s = 0.0, h IN hopList | s + h) / size(hopList), 2) AS avgHops,
       collect([hops, paths]) AS distribution;

CALL gds.graph.drop('likesPaths') YIELD graphName RETURN graphName;

// Видаляємо проєкцію та тимчасові ребра
CALL gds.graph.drop('userGraph');
MATCH ()-[sim:SIMILAR]-() DELETE sim;
