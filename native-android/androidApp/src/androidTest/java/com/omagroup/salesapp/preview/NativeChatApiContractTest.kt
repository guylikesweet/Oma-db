package com.omagroup.salesapp.preview

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NativeChatApiContractTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val server = MockWebServer()
    private lateinit var api: OmaApi

    @Before
    fun setUp() {
        server.start()
        TokenVault.clear(context)
        TokenVault.save(context, "chat-contract-token")
        api = OmaApi(context, server.url("/api").toString().removeSuffix("/"))
    }

    @After
    fun tearDown() {
        TokenVault.clear(context)
        server.shutdown()
    }

    @Test
    fun chatTimelineUsesAuthenticatedPaginatedEndpoint() {
        server.enqueue(
            MockResponse().setHeader("Content-Type", "application/json")
                .setBody("""[{"id":31,"content":"Hello team","sender_user_id":7}]""")
        )
        val rows = api.chatMessages(limit = 50, beforeId = 90)
        val request = server.takeRequest()
        assertEquals("GET", request.method)
        assertEquals("/api/v1/chat/messages?limit=50&before_id=90", request.path)
        assertEquals("Bearer chat-contract-token", request.getHeader("Authorization"))
        assertEquals(31, rows.getJSONObject(0).getInt("id"))
    }

    @Test
    fun sendMessagePreservesIdempotencyReplyAndAnnieRoutingFlag() {
        server.enqueue(
            MockResponse().setResponseCode(201)
                .setHeader("Content-Type", "application/json")
                .setBody("""{"id":32,"content":"@Annie how many batches are in transit?"}""")
        )
        api.sendChatMessage(
            "@Annie how many batches are in transit?",
            clientOperationId = "chat-operation-32",
            localAnnie = true,
            replyToId = 31
        )
        val request = server.takeRequest()
        val body = JSONObject(request.body.readUtf8())
        assertEquals("POST", request.method)
        assertEquals("/api/v1/chat/messages", request.path)
        assertEquals("Bearer chat-contract-token", request.getHeader("Authorization"))
        assertEquals("chat-operation-32", body.getString("client_operation_id"))
        assertEquals(31, body.getInt("reply_to_id"))
        assertTrue(body.getBoolean("local_annie"))
    }

    @Test
    fun reactionsUseServerToggleEndpoint() {
        server.enqueue(
            MockResponse().setHeader("Content-Type", "application/json")
                .setBody("""{"id":31,"reactions":{"👍":2},"my_reactions":["👍"]}""")
        )
        api.reactChatMessage(31, "👍", add = true)
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/api/v1/chat/messages/31/react", request.path)
        assertEquals("👍", JSONObject(request.body.readUtf8()).getString("emoji"))
    }

    @Test
    fun editAndDeleteUseMessageScopedEndpoints() {
        server.enqueue(
            MockResponse().setHeader("Content-Type", "application/json")
                .setBody("""{"id":31,"content":"Corrected message","edited":true}""")
        )
        server.enqueue(
            MockResponse().setHeader("Content-Type", "application/json")
                .setBody("""{"id":31,"deleted":true}""")
        )
        api.updateChatMessage(31, "Corrected message")
        api.deleteChatMessage(31)
        val edit = server.takeRequest()
        val delete = server.takeRequest()
        assertEquals("PATCH", edit.method)
        assertEquals("/api/v1/chat/messages/31", edit.path)
        assertEquals("Corrected message", JSONObject(edit.body.readUtf8()).getString("content"))
        assertEquals("DELETE", delete.method)
        assertEquals("/api/v1/chat/messages/31", delete.path)
    }
}
