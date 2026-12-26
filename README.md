# Veto

Veto is a macOS app that cuts a wall of AI text down to what needs a decision from you.

It stays on the screen as a small dot. Select a long answer or open an email, press a shortcut, and Veto shows one sentence first. The details come after it, only if you want them.

![The first page of Veto after it read a long AI answer: the new checkout works, but 1,840 saved cards didn't carry over. Three facts, then the decision: whether to email the affected customers before January 14. Two replies are ready](docs/present.png)

- It uses the AI you connect: Ollama, LM Studio, an API key, or a tool such as Claude Code. It has no server, no account and no analytics.
- Code, not a prompt, drops a line with a number that the text never says. Small counts, such as "three", are not checked.
- In a large window, press "See More", then "Compare with the Original", and point at a line: the words that support it are marked in the original. It also counts the passages that the list does not point to. The marks say where to look. They do not say that the line is true.

![The list of points with one selected, and the original beside it with the matching words marked. A note says that 6 passages were left out of the list](docs/read.png)

The interface is in English and in Brazilian Portuguese. It follows the language of your Mac: Portuguese on a Mac in Portuguese, English on any other. To choose one, open the settings and change `Idioma / Language`. The change takes effect when you open Veto again. Present and its questions answer in the language of the interface. Explain, Listen and Refine keep the language of the text. The names of the settings below are the English ones. Both pictures come from a test of the app: its own screens, with a real answer of Claude about an invented text.

## What it does

| Feature | Default shortcut | What you get |
| --- | --- | --- |
| Present | `Option+Shift+P` (the window under the pointer), `Option+Shift+C` (clipboard) | The conclusion first, then the points one at a time, in a window or full screen. When the text asks you something, it drafts a reply. Numbers are checked against the source. |
| Explain | `Option+Shift+E` | A small card beside the selected text that explains it. You can continue the conversation there. |
| Listen | `Option+Shift+L` | A short spoken brief of the selected text. |
| Refine | `Option+Shift+R` | The selected text, or your loose idea, rewritten with a template. It replaces the selection when you accept it. |
| Prompt | `Option+Shift+M` | Turns a loose thought into a clear prompt. |
| Brainstorm by voice | `Option+Shift+B` | You talk freely, it asks you questions and writes the prompt. |
| Options | None, you can set one | You compare ways to do something and leave with a plan. |
| Chat | `Command+Shift+E` | Conversations with any connected model, with a working folder, web search and diagrams. |
| History | `Command+Shift+K` | Finds what you opened before. |

These global shortcuts also exist: `Option+Shift+O` (the window under the pointer, with Claude), `Option+Shift+V` (talk about the text or the screen), `Option+Shift+D` (diagram), `Option+Shift+A` (anonymous chat), `Option+Shift+S` (the Slack link you copied), `Option+Command+E` (show or hide the chat), `Control+Shift+E` (explain the copied text) and `Control+Shift+T` (send the text to the Radar of MiniBox).

You can change every shortcut in the settings.

## Install

**[Download Veto for Mac](https://github.com/tyagow/veto/releases/latest)**. It needs macOS 14 or later, and runs on Apple silicon and on Intel. Open the zip and move Veto to Applications. The app is signed, and Apple has checked it for malicious software.

Veto has no AI of its own. Connect one in Settings: see [AI providers](#ai-providers).

### Build it from source

You need macOS 14 or later and a Swift 6 toolchain (Xcode or the Command Line Tools). There are no package dependencies.

```sh
git clone https://github.com/tyagow/veto && cd veto
./scripts/build.sh             # builds dist/Veto.app
./scripts/build.sh --install   # also copies it to /Applications and opens it
./scripts/test.sh              # runs the tests
python3 scripts/check-english.py  # finds texts of the interface with no English
```

The build is signed ad hoc unless you set `VETO_SIGN_IDENTITY`. With an ad hoc signature, macOS asks for the permissions again after each build. If you give that build to another person, macOS blocks it until they allow it in System Settings > Privacy & Security.

## AI providers

Veto has no server and no account of its own. It calls what you connect:

- **On your Mac or your network:** Ollama, LM Studio, a local Splash server, or any OpenAI-compatible address. That address can also be on the internet, and it can have a key.
- **With your API key:** Google Gemini and OpenAI. Their key fields appear in Settings > Voices when you choose a live voice. Anthropic, xAI Grok and OpenRouter have no key field. The Chat uses them only if their key is in the environment of the app (`ANTHROPIC_API_KEY`, `XAI_API_KEY`, `OPENROUTER_API_KEY`).
- **Command line tools you already signed in to:** Claude Code, Codex, Gemini, Cursor, Antigravity, Pi.

Splash is a local model server, with the same API as OpenAI, that this repository does not include and that you do not need.

Until you choose, Present and Refine try only a Splash server on your Mac, or a server of your own network that you already set. So add an AI before you start:

- **Ollama:** run `ollama pull` with the name of a model, and leave Ollama open. In Settings > AI, on the line "Add", open "Choose…" and pick the model under "On your network".
- **An API key:** in the same menu, pick "Another Address…". Give the address of the service (for example `https://openrouter.ai/api/v1`), the name of the model and the key, and use "Save and Test".

Then use the arrows to put it first in the list.

## What leaves your Mac

Nothing goes to the author of this app. This is what goes to others:

- **Text and pictures** go to the provider that answers. A cloud provider receives the text you send it.
- **The clipboard can go with the window.** When you present a window and the text you copied last seems to be about it, that text goes to the same AI, a cloud one too. A copy that looks like a password or a key is left out, but the check can miss one, such as a password inside a sentence.
- **Chat, Explain and Listen can fall back to the cloud, and this is off by default.** When your local model fails, Veto says so and the text does not go to the cloud. If you turn on "Use the cloud if the local AI fails" (Settings > AI), the text goes to a cloud provider you connected, by key or by a signed-in command line tool. The same switch lets a connected provider take over when the cloud one you chose fails. Assistant and meeting conversations stay on your own machines, with the switch on or off.
- **Your list of AIs** (Settings > AI) is a separate choice. Present and Refine send the text to a cloud provider when you put one in that list and it is its turn. Chat, Explain and Listen use the next cloud provider in the list only if the AI that failed was a cloud one, or if the switch is on.
- **`Option+Shift+O` sends the window under the pointer to Claude** on purpose. If the text looks like it has a password or a key, it is not sent. Present and its questions then ask only the AIs of your Mac or your network. The check looks for common patterns, so it can miss one. Refine, Prompt and the options studio hide such a text before a cloud AI gets it. Chat, Explain and Listen do not make this check on a text.
- **A picture that shows a password** does not go to an AI on the internet, from any part of the app. Veto reads the words of the picture on your Mac first. This check can also miss one.
- **The menu of the dot** reads the selected text and the window in front when you open it, but only if you have set another Mac of yours. It asks that Mac, or this one if it does not answer, for 3 things to do. It does not ask the cloud, and it does not read password managers.
- **Your name:** Present gives the full name of your Mac user only to an AI on your own machines, so that a reply is written from your side. Any AI on the internet gets the question without it.
- **Agents in a folder:** the working folder of the Chat is read only by default. The AI gets the text of some files of it inside the question, and Veto does not open the folder to it. Codex, Gemini, Cursor and Antigravity run with their own read-only or sandbox option, which is their promise and not a check of Veto. They may still read files on your disk, and what they read goes to their provider. "Agentic Pi", which uses only your own machines, can open and search the files, but not change them or run commands. If you turn on "Let the AI change the files" (Settings > Chat), it can change the files of that folder and run commands with your user, and it knows the full path of the folder. For Pi, the button "Allow Editing Files" does the same for one conversation.
- **Speech:** the default voice sends the text it reads to Microsoft through `edge-tts` (it needs `edge-tts` or `uv`). With `uv`, Veto downloads the current `edge-tts` from PyPI, with no fixed version, and keeps it in `~/.cache/minibox`. You can choose OpenAI, which also receives the text, or the offline macOS voice.
- **Dictation and Brainstorm** turn your voice into text on your Mac, with Apple speech recognition. If your Mac cannot do that for your language, dictation does not start and tells you what to turn on.
- **Live voices** in Brainstorm are optional. They send your voice to OpenAI or Google with your key, and those services charge you.
- **Web search** queries go to DuckDuckGo and Wikipedia, or to Brave or Exa when `BRAVE_API_KEY` or `EXA_API_KEY` is set in the environment of the app.
- **Links** you ask it to read are opened from your Mac. A Slack link needs your own Slack token. A GitHub link is read with `gh`, if you have it. When the active account cannot open it, Veto tries the other accounts signed in to `gh`, without changing the active one.
- **YouTube links:** the title and the transcript come from youtube.com, or from `yt-dlp` if that fails and you have it.
- **Some diagrams** load the Mermaid library from cdn.jsdelivr.net. The pages that an AI draws can load nothing else from the internet.

History, conversations and settings stay in `~/Library/Application Support` and the app preferences. The audio of what it reads aloud stays in `~/Music/MiniBox/AudioBrief` until you delete it.

## Permissions

macOS asks for each one. Veto works without the ones you do not use.

| Permission | Why |
| --- | --- |
| Accessibility | To read the selected text and to put the result back |
| Screen Recording | To read the window under the pointer when you ask, or the one in front when you click the dot |
| Microphone, Speech Recognition | Dictation and Brainstorm |
| Camera | Optional hand control of the big panel |
| Automation | To read a page in the browser where you are already signed in |
| Local Network | To reach a model on another computer of yours |

## Limits

- Models make mistakes. Veto checks the numbers of an answer against the source. It checks names and words too, when the text and the interface are both in English or both in Portuguese. It can still miss something. Read the source before a decision that matters.
- API keys for the text providers are saved as plain text in the preferences of the app, not in the Keychain. The Slack token is in a file that only your user can read.
- Veto can listen on `127.0.0.1:4791` for a companion iPhone app that is not in this repository. This is off by default ("Answer the iPhone", in Settings). When it is on, it has no password: any program on your Mac can use it, and so can your other devices if you publish the port with Tailscale.
- If you use T3 Code, Refine and Prompt read its local database (`~/.t3/userdata/statev2.sqlite`) to find the project and the last messages of the conversation in front. They only read it. What they find goes to the AI that answers.
- If the two control programs of a Splash server are in `~/.local/bin`, Veto starts the server it needs and stops the other one, because both do not fit in memory.
- Some buttons talk to MiniBox, a separate app that is not public. Without it, those buttons say that it is closed.
- The code keeps the first names of the project: the modules are called `MiniBox*` and `PrismTool`, and the binary is called `Apresentacao`.
- There is an updater in the code, pointed at the releases of this repository, but the app does not use it yet. To update, download the new version and replace the app in Applications.

## License

MIT. See [LICENSE](LICENSE).
