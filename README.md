# revit-connect

Un skill Claude qui vous guide **pas à pas** pour connecter Claude à **Autodesk Revit**, même si vous n'y connaissez rien. Ensuite, vous parlez à Revit en français : « liste les pièces et leurs surfaces », « crée une grille de 5 m », « trace les murs du rez-de-chaussée »…

## Ce qu'il vous faut

- **Windows** et **Revit 2020 à 2026**, avec une licence active. Revit LT ne fonctionne pas : il n'accepte aucun plugin.
- **Claude Code** (VS Code, application de bureau ou terminal) et un abonnement Claude. Pour l'installer, ouvrez PowerShell et collez :
  ```
  irm https://claude.ai/install.ps1 | iex
  ```

Ni Node.js, ni Python, ni Visual Studio : le skill installe lui-même ce qu'il faut.

## Installation

### Option A : sans Git, la plus simple

1. Sur cette page : bouton vert **Code > Download ZIP**, puis décompressez.
2. Copiez le dossier `plugins\revit-connect\skills\revit-connect` dans `C:\Users\<votre nom>\.claude\skills\` (créez le dossier `skills` s'il n'existe pas).
3. Ouvrez une nouvelle conversation Claude.

### Option B : en plugin (Git nécessaire)

```
/plugin marketplace add radjinisrin-spec/revit-connect
/plugin install revit-connect@revit-connect
```

## Utilisation

Dites à Claude **« connecter Revit »** et suivez. Il s'occupe des installations ; il vous restera quelques clics dans Revit.

## À savoir

- Travaillez toujours sur une **copie** de votre projet.
- À chaque démarrage de Revit : **Compléments > Revit MCP Switch**.
- Le plugin Revit accepte les connexions du réseau sans mot de passe. Le skill propose de bloquer cet accès : acceptez.
- L'installation a été testée sur un Windows sans Node, avec un Revit simulé. Si quelque chose diffère dans votre Revit, envoyez une capture à Claude.

## Licence

MIT. Le plugin [mcp-servers-for-revit](https://github.com/mcp-servers-for-revit/mcp-servers-for-revit) (MIT) est téléchargé depuis sa source et n'est pas inclus ici. Revit et Autodesk sont des marques d'Autodesk ; ce projet n'est ni affilié à Autodesk ni approuvé par Autodesk.
