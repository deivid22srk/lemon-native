package com.lemonnative.app

import android.content.Context
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.platform.LocalContext
import androidx.activity.compose.setContent
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import android.net.Uri
import android.provider.DocumentsContract

/** Entrada do catálogo de ports. Lida de assets/catalog.json (só metadados). */
data class PortEntry(val id: String, val name: String, val version: String)

fun loadCatalog(ctx: Context): List<PortEntry> = try {
    val txt = ctx.assets.open("catalog.json").bufferedReader().readText()
    val arr = org.json.JSONArray(txt)
    (0 until arr.length()).map {
        val o = arr.getJSONObject(it)
        PortEntry(o.getString("id"), o.getString("name"), o.getString("version"))
    }
} catch (e: Exception) { emptyList() }

/** Converte uma tree URI do SAF para o caminho /storage que o core consegue abrir. */
fun treeUriToPath(ctx: Context, uri: Uri): String? {
    val docId = try { DocumentsContract.getTreeDocumentId(uri) } catch (e: Exception) { return null }
    val (vol, rel) = docId.split(":", limit = 2).let {
        if (it.size == 2) it[0] to it[1] else return null
    }
    val base = if (vol.equals("primary", true)) "/storage/emulated/0" else "/storage/$vol"
    return if (rel.isEmpty()) base else "$base/$rel"
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { Theme { App() } }
    }
}

@Composable
fun App() {
    val ctx = LocalContext.current
    val ports = remember { loadCatalog(ctx) }
    var selected by remember { mutableStateOf<PortEntry?>(null) }

    MaterialTheme {
        Surface(Modifier.fillMaxSize()) {
            if (selected == null) {
                LazyColumn(Modifier.fillMaxSize().padding(16.dp)) {
                    item { Text("Lemon Native", style = MaterialTheme.typography.headlineMedium) }
                    item { Text("Ports disponíveis", style = MaterialTheme.typography.titleMedium) }
                    items(ports) { p ->
                        Card(
                            onClick = { selected = p },
                            modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp),
                        ) {
                            Column(Modifier.padding(16.dp)) {
                                Text(p.name, style = MaterialTheme.typography.titleLarge)
                                Text("v${p.version}  •  ${p.id}")
                            }
                        }
                    }
                }
            } else {
                PortPage(selected!!) { selected = null }
            }
        }
    }
}

@Composable
fun PortPage(port: PortEntry, onBack: () -> Unit) {
    val ctx = LocalContext.current
    var gameDir by remember { mutableStateOf<String?>(null) }
    var status by remember { mutableStateOf("não configurado") }
    var log by remember { mutableStateOf("") }
    val native = remember { NativePort(port.id) }

    val picker = androidx.activity.compose.rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocumentTree()
    ) { uri ->
        if (uri != null) {
            treeUriToPath(ctx, uri)?.let { gameDir = it; status = "pasta selecionada" }
        }
    }

    Column(Modifier.fillMaxSize().padding(16.dp)) {
        Text(port.name, style = MaterialTheme.typography.headlineMedium)
        Text("status: $status")
        gameDir?.let { Text("pasta: $it", style = MaterialTheme.typography.bodySmall) }
        Spacer(Modifier.height(12.dp))
        Row {
            Button(onClick = { picker.launch(null) }) { Text("Selecionar pasta do jogo") }
            Spacer(Modifier.width(8.dp))
            Button(enabled = gameDir != null && native.available,
                   onClick = {
                       status = "compilando..."
                       log = native.build(gameDir!!) { stage, pct, msg ->
                           status = "$stage $pct%"; log += "[$stage] $msg\n"
                       }
                       status = "pronto"
                   }) { Text("Build") }
        }
        Spacer(Modifier.height(8.dp))
        Button(enabled = native.available, onClick = { native.launch(gameDir ?: "") }) { Text("Jogar") }
        Spacer(Modifier.height(12.dp))
        if (!native.available) Text("lib nativa do port ainda não incluída neste build (ver STATUS.md).",
                                    style = MaterialTheme.typography.bodySmall)
        Text("log do build", style = MaterialTheme.typography.titleSmall)
        Text(log.ifEmpty { "—" }, style = MaterialTheme.typography.bodySmall)
        Spacer(Modifier.height(8.dp))
        OutlinedButton(onClick = onBack) { Text("Voltar") }
    }
}
