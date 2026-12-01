multibranchPipelineJob('diaries-editor-pipeline') {
    branchSources {
        git {
            id = 'diaries-editor-pipeline'
            remote('https://github.com/rsmaxwell/diaries-editor-pipeline.git')
        }
    }
}
