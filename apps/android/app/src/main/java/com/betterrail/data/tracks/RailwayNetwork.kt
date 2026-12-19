package com.betterrail.data.tracks

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.util.PriorityQueue

/** A point on the track, in degrees */
data class TrackCoordinate(val latitude: Double, val longitude: Double)

/**
 * Israel's active heavy-rail tracks from OpenStreetMap (`packages/railways`), with each station projected onto a track.
 * Shortest paths along it draw a train's line between its stops. A station it doesn't cover has no path: callers decide
 * how to bridge it rather than getting a straight line across land. (iOS: RailwayNetwork.swift)
 */
class RailwayNetwork(json: String) {
    private class Connection(val node: Int, val edge: Int, val length: Double)

    private class Edge(val from: Int, val to: Int, val coordinates: List<TrackCoordinate>)

    @Serializable
    private class File(val stations: Map<String, Int>, val vertices: List<List<Double>>, val edges: List<FileEdge>)

    @Serializable
    private class FileEdge(val from: Int, val to: Int, val length: Double, val coordinates: List<List<Double>>)

    private val stations: Map<Int, Int>
    private val vertices: List<TrackCoordinate>
    private val edges: List<Edge>
    private val connections: List<List<Connection>>
    private val paths = HashMap<Pair<Int, Int>, List<TrackCoordinate>?>()

    init {
        val file = parser.decodeFromString<File>(json)
        val point = { pair: List<Double> -> TrackCoordinate(pair[0], pair[1]) }
        stations = file.stations.mapNotNull { (id, vertex) -> id.toIntOrNull()?.let { it to vertex } }.toMap()
        vertices = file.vertices.map(point)
        edges = file.edges.map { Edge(it.from, it.to, it.coordinates.map(point)) }
        val joined = List(vertices.size) { ArrayList<Connection>() }
        file.edges.forEachIndexed { index, edge ->
            joined[edge.from] += Connection(edge.to, index, edge.length)
            joined[edge.to] += Connection(edge.from, index, edge.length)
        }
        connections = joined
    }

    /** Where the station sits on the track, or null if the network doesn't cover it */
    fun trackCoordinate(stationId: Int): TrackCoordinate? = stations[stationId]?.let(vertices::get)

    /** The track between two stations, from the first to the second, or null if either isn't on the network. Cached. */
    fun path(from: Int, to: Int): List<TrackCoordinate>? {
        val key = from to to
        synchronized(paths) { if (paths.containsKey(key)) return paths[key] }
        val result = shortestPath(from, to)
        synchronized(paths) {
            paths[key] = result
            paths[to to from] = result?.reversed()
        }
        return result
    }

    /**
     * One line through consecutive stops: the track between each pair, or a straight segment between that pair's track
     * positions (else its given coordinates) where the network can't route it.
     */
    fun line(stops: List<Pair<Int, TrackCoordinate>>): List<TrackCoordinate> {
        val line = ArrayList<TrackCoordinate>()
        stops.forEachIndexed { index, (id, given) ->
            val position = trackCoordinate(id) ?: given
            if (index == 0) {
                line += position
                return@forEachIndexed
            }
            val segment = path(stops[index - 1].first, id) ?: listOf(line.last(), position)
            // Each segment starts where the last one ended
            line += if (segment.firstOrNull() == line.last()) segment.drop(1) else segment
        }
        return line
    }

    private fun shortestPath(fromStation: Int, toStation: Int): List<TrackCoordinate>? {
        val from = stations[fromStation] ?: return null
        val to = stations[toStation] ?: return null
        if (from == to) return listOf(vertices[from])

        val distances = DoubleArray(vertices.size) { Double.POSITIVE_INFINITY }
        val via = IntArray(vertices.size) { -1 }
        val previous = IntArray(vertices.size) { -1 }
        val frontier = PriorityQueue<Pair<Int, Double>>(compareBy { it.second })
        distances[from] = 0.0
        frontier += from to 0.0
        while (true) {
            val (node, distance) = frontier.poll() ?: break
            if (distance != distances[node]) continue
            if (node == to) break
            for (connection in connections[node]) {
                val next = distance + connection.length
                if (next >= distances[connection.node]) continue
                distances[connection.node] = next
                previous[connection.node] = node
                via[connection.node] = connection.edge
                frontier += connection.node to next
            }
        }
        if (!distances[to].isFinite()) return null

        val steps = ArrayList<Pair<Int, Boolean>>()
        var node = to
        while (node != from) {
            val edge = via[node]
            steps += edge to (edges[edge].from == node)
            node = previous[node]
        }
        val result = ArrayList<TrackCoordinate>()
        for ((edge, reversed) in steps.asReversed()) {
            val shape = edges[edge].coordinates
            val ordered = if (reversed) shape.asReversed() else shape
            result += if (result.isEmpty()) ordered else ordered.drop(1)
        }
        return result
    }

    private companion object {
        val parser = Json { ignoreUnknownKeys = true }
    }
}
