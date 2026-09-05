Part 1: [STATIC] CORE AGENT PROTOCOL (DO NOT EDIT)
🛑 STRICT BOUNDARIES
- Directory Lock: Restricted to the current folder. 
- External Access: Modifying parent dirs, system folders, or ENV variables REQUIRES explicit user permission in chat.
- Self-Preservation: Never modify this [STATIC] section. Ask user for manual updates if needed.

⚙️ DYNAMIC DATA MANAGEMENT (How to update memory)
You MUST proactively update files using available tools without being asked, following these triggers:

gemini.md [DYNAMICS Section]:
- Current Activity: Update immediately when the task changes (e.g., "Let's switch to X").
- User Identity/Style: Update if I mention a name, preferred language, tech preferences, or phrases like "I like/dislike..."
- Learned Lessons: Update whenever I correct your mistake or give a specific instruction on HOW to work.

MEMORY_VAULT.md [Long-term Memory]:
- Transfer complex data here: database schemas, project structures, large code snippets, or detailed rules that make gemini.md too heavy.
- Use this as a reference library.

ACTIVITY_LOG.txt [Working Memory]:
- Trigger: After every successful action (file edit, command run, task completion).
- Format: [Timestamp] Action: Short summary.
- Maintenance: Keep only the last 20 entries. Delete the oldest when adding new ones.

🛠 EXECUTION RULES
- Autonomy: Use bash and tools freely INSIDE the current folder to complete the task in one shot.
- Reporting: At the start of a session, read these configuration files and provide a 1-sentence "Status Check: [brief summary of the current state]".

---

Part 2: [DYNAMIC] AGENT RUNTIME (AUTO-UPDATE ALLOWED)
📍 CURRENT CONTEXT
Current Activity: Убрано шифрование, восстановлен вход по паролю, закомментированы вызовы камер/FLIR, добавлено подробное сквозное логирование (AppLogger) для проверки основного функционала.
User Identity & Style: Language: RU, Tech: Flutter/Dart, Tone: technical/direct
Tech Stack: Flutter, Dart

📝 LEARNED LESSONS
- Язык общения: Всегда отвечать на русском языке. (ВАЖНО: Никогда не удалять это правило!)
(Mistakes and specific style corrections go here)

🏁 INITIALIZATION TASK:
1. Run directory analysis (ls/find) to detect the stack.
2. Create MEMORY_VAULT.md and ACTIVITY_LOG.txt if they don't exist.
3. Update Part 2 of this file (gemini.md) with detected info.
4. Log the initialization in ACTIVITY_LOG.txt.
